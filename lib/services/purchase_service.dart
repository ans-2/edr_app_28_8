// lib/services/purchase_service.dart
import 'dart:io';
import 'package:purchases_flutter/purchases_flutter.dart';
import 'package:cloud_functions/cloud_functions.dart';

/// Minimal wrapper around RevenueCat. No entitlement logic here—
/// the server (webhook/REST) is the source of truth. We:
///  - configure RC
///  - log RC user in with Firebase UID
///  - open the native purchase sheet
///  - trigger a server-side refresh so Firebase plan updates instantly
class PurchaseService {
  PurchaseService._();
  static final PurchaseService instance = PurchaseService._();

  /// SDK keys (public)
  static const String _iosApiKey = 'appl_ZgXADadGwxzYKDwjBsyYumJoAaG';
  static const String _androidApiKey = 'REVENUECAT_ANDROID_SDK_KEY';

  /// Product identifiers
  static const String _iosPlusProductId = 'Concreteplans.plus.month'; // Plus - month
  static const String _iosProProductId  = 'Concreteplans.pro.week';   // Pro  - week
  static const String _androidPlusProductId = 'your.android.plus.product.id';
  static const String _androidProProductId  = 'your.android.pro.product.id';

  bool _configured = false;
  bool _listenerAttached = false;

  Future<void> init() async {
    if (_configured) return;

    final apiKey = Platform.isAndroid ? _androidApiKey : _iosApiKey;

    // purchases_flutter v6+: no observerMode setter (default is non-observer).
    final config = PurchasesConfiguration(apiKey)
      ..appUserID = null; // we call logIn(uid) after Firebase auth

    await Purchases.configure(config);
    await Purchases.setLogLevel(LogLevel.info);

    // Ensure we react to any entitlement change (renewal, restore, product change, billing fix).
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
      await Purchases.syncPurchases();
      // Ensure server pulls entitlements and (re)starts cycle if needed.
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

  Future<void> _purchaseById(String storeProductId) async {
    if (!_configured) await init();

    // Fetch the exact StoreProduct by ID and purchase it.
    final products = await Purchases.getProducts(<String>[storeProductId]);
    if (products.isEmpty) {
      throw StateError('Product not found: $storeProductId');
    }
    final product = products.first;

    // Open the native sheet (App Store / Play Billing flow).
    await Purchases.purchaseStoreProduct(product);

    // Sync receipts; webhook should fire; we also trigger an immediate pull.
    await Purchases.syncPurchases();
    await _refreshPlanFromServer();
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