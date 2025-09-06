// lib/services/purchase_service.dart
import 'dart:io';
import 'package:flutter/services.dart'; // ← NEW: for PlatformException
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:cloud_functions/cloud_functions.dart';

/// Minimal wrapper around RevenueCat. No entitlement logic here—
/// the server (webhook/REST) is the source of truth. We:
///  - configure RC
///  - log RC user in with Firebase UID
///  - preflight check to block cross-account purchases if another login owns an active sub
///  - open the native purchase sheet
///  - trigger a server-side refresh so Firebase plan updates instantly
class PurchaseService {
  PurchaseService._();
  static final PurchaseService instance = PurchaseService._();

  /// SDK keys (public)
  static const String _iosApiKey = 'appl_ZgXADadGwxzYKDwjBsyYumJoAaG';
  static const String _androidApiKey = 'REVENUECAT_ANDROID_SDK_KEY';

  /// Product identifiers
  static const String _iosPlusProductId = 'Edr.plus.month'; // Plus - month
  static const String _iosProProductId  = 'Edr.pro.week';   // Pro  - week
  static const String _androidPlusProductId = 'your.android.plus.product.id';
  static const String _androidProProductId  = 'your.android.pro.product.id';

  bool _configured = false;
  bool _listenerAttached = false;

  Future<void> init() async {
    if (_configured) return;

    final apiKey = Platform.isAndroid ? _androidApiKey : _iosApiKey;

    final config = PurchasesConfiguration(apiKey)
      ..appUserID = null; // we call logIn(uid) after Firebase auth

    await Purchases.configure(config);
    await Purchases.setLogLevel(LogLevel.info);

    _attachCustomerInfoListener();
    _configured = true;
  }

  void _attachCustomerInfoListener() {
    if (_listenerAttached) return;
    Purchases.addCustomerInfoUpdateListener((_) async {
      // Any entitlement change -> ask server to pull from RC and update Firestore/usage.
      await _refreshPlanFromServer();
    });
    _listenerAttached = true;
  }

  /// Log RevenueCat in with Firebase UID so webhook/REST can resolve /users/{uid}.
  Future<void> logIn(String uid) async {
    if (!_configured) await init();
    try {
      await Purchases.logIn(uid);
      // Clear any stale cache to make preflight more reliable.
      await Purchases.invalidateCustomerInfoCache();
      await Purchases.syncPurchases();
      await _refreshPlanFromServer();
    } catch (_) {
      // If login fails, RC will use anonymous ID; webhook/REST won't map to a UID.
    }
  }

  /// Clear RC user on sign-out (prevents entitlements bleeding across accounts).
  Future<void> logOut() async {
    if (!_configured) return;
    try {
      await Purchases.logOut();
    } catch (_) {}
  }

  /// Public helpers the UI can call.
  Future<void> purchasePlus() => _purchaseById(_plusId);
  Future<void> purchasePro()  => _purchaseById(_proId);

  Future<void> restorePurchases() async {
    if (!_configured) await init();
    await Purchases.restorePurchases();
    await Purchases.syncPurchases();
    await _refreshPlanFromServer(); // <- pull latest entitlements → update Firestore
  }

  // ----- Internals -----

  String get _plusId =>
      Platform.isAndroid ? _androidPlusProductId : _iosPlusProductId;
  String get _proId  =>
      Platform.isAndroid ? _androidProProductId  : _iosProProductId;

  /// Preflight guard:
  /// - Goal: if this device’s App Store / Play account already has an ACTIVE sub
  ///   owned by a DIFFERENT EDR login, BLOCK before opening the pay sheet.
  ///
  /// Requires RC dashboard policy:
  ///   - Transfer on Purchase: OFF
  ///   - Transfer on Restore : OFF
  ///   - Block purchases for different App User IDs: ON
  ///
  /// Behavior:
  ///   - We sync + restore. If RC detects the receipt belongs to another App User ID,
  ///     it throws `receiptAlreadyInUseError`. We convert it into a friendly error and block.
  ///   - If restore succeeds and shows an active entitlement for THIS login, we also
  ///     block (user already subscribed) with a friendly message.
  Future<void> _preflightGuard() async {
    try {
      // Make sure RC has the freshest view of the store receipt.
      await Purchases.syncPurchases();

      // This will NOT transfer ownership if "Transfer on Restore" is OFF.
      // If another App User ID owns an active receipt, RC throws receiptAlreadyInUseError.
      final info = await Purchases.restorePurchases();

      // If the current user already has an active entitlement, avoid double purchase UX.
      if (info.entitlements.active.isNotEmpty) {
        throw PlatformException(
          code: 'already_active_here',
          message:
              'You already have an active plan on this account. You can manage or change it from the App Store/Google Play.',
        );
      }
    } on PlatformException catch (e) {
      final code = PurchasesErrorHelper.getErrorCode(e);

      if (code == PurchasesErrorCode.receiptAlreadyInUseError) {
        // This is the case we want: active sub exists but owned by another EDR login.
        throw PlatformException(
          code: 'receipt_in_use_blocked',
          message:
              'This Apple/Google account already has an active subscription on a different Account. '
              'Please sign into that account or cancel the existing subscription first.',
        );
      }

      // Surface user-friendly cancel copy if the system sheet was canceled during restore (rare).
      if (code == PurchasesErrorCode.purchaseCancelledError) {
        throw PlatformException(
          code: 'user_cancelled',
          message: 'Purchase cancelled. You were not charged.',
        );
      }

      // Pass through other errors (network, store unavailable, etc.)
      rethrow;
    }
  }

  Future<void> _purchaseById(String storeProductId) async {
    if (!_configured) await init();

    // 1) Preflight — block cross-account purchase before opening the sheet.
    await _preflightGuard();

    // 2) Fetch the exact StoreProduct by ID and purchase it.
    final products = await Purchases.getProducts(<String>[storeProductId]);
    if (products.isEmpty) {
      throw StateError('Product not found: $storeProductId');
    }
    final product = products.first;

    try {
      await Purchases.purchaseStoreProduct(product);

      // 3) Sync receipts; webhook should fire; we also trigger an immediate pull.
      await Purchases.syncPurchases();
      await _refreshPlanFromServer();
    } on PlatformException catch (e) {
      final code = PurchasesErrorHelper.getErrorCode(e);

      if (code == PurchasesErrorCode.purchaseCancelledError) {
        // Calm, friendly cancel message (no scary text).
        throw PlatformException(
          code: 'user_cancelled',
          message: 'Purchase cancelled. You were not charged.',
        );
      }

      if (code == PurchasesErrorCode.receiptAlreadyInUseError) {
        // Belt-and-suspenders: should already be blocked by preflight, but keep it friendly.
        throw PlatformException(
          code: 'receipt_in_use_blocked',
          message:
              'This Apple/Google account already has an active subscription on a different Account. '
              'Please sign into the original account to use it, or cancel it and subscribe on this account after it expires.'
        );
      }

      // Let other errors bubble so the UI can show a generic error.
      rethrow;
    }
  }

  /// Call the callable `refreshPlanFromRevenueCat` so the server pulls
  /// entitlements via RC REST and writes `/users/{uid}` immediately.
  Future<void> _refreshPlanFromServer() async {
    try {
      final fx = FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('refreshPlanFromRevenueCat');
      await fx.call(<String, dynamic>{});
    } catch (_) {
      // Non-fatal: the webhook will still update shortly after.
    }
  }
}