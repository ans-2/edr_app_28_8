import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'; // for Clipboard

/// Default premix density (kg/m^3)
const double _kPremixDensityKgPerM3 = 2130.0; // ≈133 lb/ft^3
const double _KG_PER_M3_TO_LB_PER_FT3 = 133.0; // label reference

class CalculatorScreen extends StatefulWidget {
  const CalculatorScreen({super.key});
  @override
  State<CalculatorScreen> createState() => _CalculatorScreenState();
}

class _CalculatorScreenState extends State<CalculatorScreen> {
  // ==== Theme (match app) ====
  static const Color _bg = Colors.black;
  static const Color _card = Color(0xFF1F1F1F);
  static const Color _text = Colors.white;
  static const Color _textMuted = Colors.white70;
  static const Color _border = Colors.white;
  static const Color _accentGreen = Color(0xFF00C853);
  static const Color _errorRed = Color(0xFFE53935);

  // ==== Global options ====
  double _wastePct = 0.10; // 10% default
  bool _roundBagsUp = true;
  double _densityKgPerM3 = _kPremixDensityKgPerM3;

  // ==== Units (full set) ====
  static const List<String> _units = <String>[
    'feet',
    'inches',
    'yards',
    'meters',
    'centimeters',
    'millimeters',
  ];

  // ---- converters ----
  double _toMeters(double v, String u) {
    switch (u) {
      case 'feet':
        return v * 0.3048;
      case 'inches':
        return v * 0.0254;
      case 'yards':
        return v * 0.9144;
      case 'centimeters':
        return v / 100.0;
      case 'millimeters':
        return v / 1000.0;
      default:
        return v; // meters
    }
  }

  String _fix(num n, [int d = 2]) => n.isFinite ? n.toStringAsFixed(d) : '—';
  double _d(TextEditingController c) => double.tryParse(c.text.trim()) ?? 0.0;
  int _i(TextEditingController c) => int.tryParse(c.text.trim()) ?? 0;

  // ========= Validation =========
  final Map<TextEditingController, String?> _errors = {};
  String? _tubeDiamPairError; // inner >= outer

  void _setError(TextEditingController c, String? msg) {
    if (_errors[c] != msg) {
      _errors[c] = msg;
      setState(() {});
    }
  }

  bool _validatePositiveDouble(TextEditingController c) {
    final raw = c.text.trim();
    if (raw.isEmpty) {
      _setError(c, 'Required');
      return false;
    }
    final v = double.tryParse(raw);
    if (v == null) {
      _setError(c, 'Enter a number');
      return false;
    }
    if (v <= 0) {
      _setError(c, 'Must be greater than 0');
      return false;
    }
    _setError(c, null);
    return true;
  }

  bool _validatePositiveInt(TextEditingController c) {
    final raw = c.text.trim();
    if (raw.isEmpty) {
      _setError(c, 'Required');
      return false;
    }
    final v = int.tryParse(raw);
    if (v == null) {
      _setError(c, 'Enter a whole number');
      return false;
    }
    if (v <= 0) {
      _setError(c, 'Must be greater than 0');
      return false;
    }
    _setError(c, null);
    return true;
  }

  bool _anyError(Iterable<TextEditingController> ctrls) {
    return ctrls.any((c) => (_errors[c] ?? '').isNotEmpty);
  }

  void _showFixSnack() {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Please fix the highlighted fields')),
      );
  }

  // ========= Controllers & state =========
  // Slab
  final _slabL = TextEditingController(text: '5');
  final _slabW = TextEditingController(text: '2.5');
  final _slabH = TextEditingController(text: '5');
  final _slabQty = TextEditingController(text: '1');
  String _slabLUnit = 'meters';
  String _slabWUnit = 'meters';
  String _slabHUnit = 'centimeters';
  Widget? _slabResult;

  // Cylinder
  final _cylD = TextEditingController(text: '2.5');
  final _cylH = TextEditingController(text: '6');
  final _cylQty = TextEditingController(text: '1');
  String _cylDUnit = 'meters';
  String _cylHUnit = 'meters';
  Widget? _cylResult;

  // Tube (annulus)
  final _tubeD1 = TextEditingController(text: '5');
  final _tubeD2 = TextEditingController(text: '4');
  final _tubeH = TextEditingController(text: '6');
  final _tubeQty = TextEditingController(text: '1');
  String _tubeD1Unit = 'meters';
  String _tubeD2Unit = 'meters';
  String _tubeHUnit = 'centimeters';
  Widget? _tubeResult;

  // Curb & gutter (approx)
  final _curbDepth = TextEditingController(text: '40');
  final _gutterWidth = TextEditingController(text: '100');
  final _curbHeight = TextEditingController(text: '40');
  final _flagThick = TextEditingController(text: '50');
  final _curbLen = TextEditingController(text: '10');
  final _curbQty = TextEditingController(text: '1');
  String _curbDepthUnit = 'centimeters';
  String _gutterWidthUnit = 'centimeters';
  String _curbHeightUnit = 'centimeters';
  String _flagThickUnit = 'millimeters';
  String _curbLenUnit = 'meters';
  Widget? _curbResult;

  // Stairs (approx)
  final _stRun = TextEditingController(text: '300');
  final _stRise = TextEditingController(text: '150');
  final _stWidth = TextEditingController(text: '1000');
  final _stPlatform = TextEditingController(text: '1000');
  final _stSteps = TextEditingController(text: '5');
  String _stRunUnit = 'millimeters';
  String _stRiseUnit = 'millimeters';
  String _stWidthUnit = 'millimeters';
  String _stPlatformUnit = 'millimeters';
  Widget? _stResult;

  // ===== Calculations -> set a result panel =====
  void _calcSlab() {
    final ok = _validatePositiveDouble(_slabL) &
        _validatePositiveDouble(_slabW) &
        _validatePositiveDouble(_slabH) &
        _validatePositiveInt(_slabQty);
    if (!ok || _anyError([_slabL, _slabW, _slabH, _slabQty])) {
      _showFixSnack();
      return;
    }

    final l = _toMeters(_d(_slabL), _slabLUnit);
    final w = _toMeters(_d(_slabW), _slabWUnit);
    final h = _toMeters(_d(_slabH), _slabHUnit);
    final q = (_i(_slabQty)).clamp(1, 1000000);
    final vol = (l * w * h) * q;
    setState(() => _slabResult = _buildResultPanel(vol));
  }

  void _calcCyl() {
    final ok = _validatePositiveDouble(_cylD) &
        _validatePositiveDouble(_cylH) &
        _validatePositiveInt(_cylQty);
    if (!ok || _anyError([_cylD, _cylH, _cylQty])) {
      _showFixSnack();
      return;
    }

    final d = _toMeters(_d(_cylD), _cylDUnit);
    final h = _toMeters(_d(_cylH), _cylHUnit);
    final q = (_i(_cylQty)).clamp(1, 1000000);
    final vol = (math.pi * (d * d) / 4.0) * h * q;
    setState(() => _cylResult = _buildResultPanel(vol));
  }

  void _calcTube() {
    final ok = _validatePositiveDouble(_tubeD1) &
        _validatePositiveDouble(_tubeD2) &
        _validatePositiveDouble(_tubeH) &
        _validatePositiveInt(_tubeQty);
    _tubeDiamPairError = null;
    if (ok) {
      final d1 = _toMeters(_d(_tubeD1), _tubeD1Unit);
      final d2 = _toMeters(_d(_tubeD2), _tubeD2Unit);
      if (d2 >= d1) {
        _tubeDiamPairError =
            'Inner diameter must be smaller than outer diameter';
      }
    }
    setState(() {});
    if (!ok ||
        _tubeDiamPairError != null ||
        _anyError([_tubeD1, _tubeD2, _tubeH, _tubeQty])) {
      _showFixSnack();
      return;
    }

    final d1 = _toMeters(_d(_tubeD1), _tubeD1Unit);
    final d2 = _toMeters(_d(_tubeD2), _tubeD2Unit);
    final h = _toMeters(_d(_tubeH), _tubeHUnit);
    final q = (_i(_tubeQty)).clamp(1, 1000000);
    final area = (math.pi / 4.0) * (d1 * d1 - d2 * d2);
    final vol = (area * h) * q;
    setState(() => _tubeResult = _buildResultPanel(vol));
  }

  void _calcCurb() {
    final ok = _validatePositiveDouble(_curbDepth) &
        _validatePositiveDouble(_gutterWidth) &
        _validatePositiveDouble(_curbHeight) &
        _validatePositiveDouble(_flagThick) &
        _validatePositiveDouble(_curbLen) &
        _validatePositiveInt(_curbQty);
    if (!ok ||
        _anyError([
          _curbDepth,
          _gutterWidth,
          _curbHeight,
          _flagThick,
          _curbLen,
          _curbQty
        ])) {
      _showFixSnack();
      return;
    }

    final d = _toMeters(_d(_curbDepth), _curbDepthUnit);
    final gw = _toMeters(_d(_gutterWidth), _gutterWidthUnit);
    final ch = _toMeters(_d(_curbHeight), _curbHeightUnit);
    final ft = _toMeters(_d(_flagThick), _flagThickUnit);
    final L = _toMeters(_d(_curbLen), _curbLenUnit);
    final q = (_i(_curbQty)).clamp(1, 1000000);
    final area = (d * ch) + (gw * ft);
    final vol = area * L * q;
    setState(() => _curbResult = _buildResultPanel(vol));
  }

  void _calcStairs() {
    final ok = _validatePositiveDouble(_stRun) &
        _validatePositiveDouble(_stRise) &
        _validatePositiveDouble(_stWidth) &
        _validatePositiveDouble(_stPlatform) &
        _validatePositiveInt(_stSteps);
    if (!ok || _anyError([_stRun, _stRise, _stWidth, _stPlatform, _stSteps])) {
      _showFixSnack();
      return;
    }

    final run = _toMeters(_d(_stRun), _stRunUnit);
    final rise = _toMeters(_d(_stRise), _stRiseUnit);
    final width = _toMeters(_d(_stWidth), _stWidthUnit);
    final plat = _toMeters(_d(_stPlatform), _stPlatformUnit);
    final n = (_i(_stSteps)).clamp(1, 1000000);

    final totalRun = run * n;
    final totalRise = rise * n;
    final tri = 0.5 * totalRun * totalRise * width;
    final platform = width * plat * totalRise;
    final vol = tri + platform;
    setState(() => _stResult = _buildResultPanel(vol));
  }

  // ===== Result panel (uses waste% and density) =====
  Widget _buildResultPanel(double baseVolumeM3) {
    final volWithWaste = baseVolumeM3 * (1.0 + _wastePct);

    final yd3 = volWithWaste * 1.3079506193;
    final kg = volWithWaste * _densityKgPerM3;
    final lb = kg * 2.20462262185;

    num bags(double sizeLb) {
      final exact = lb / sizeLb;
      return _roundBagsUp ? exact.ceil() : exact;
    }

    final bag60 = bags(60);
    final bag80 = bags(80);

    Future<void> _copy() async {
      final text = StringBuffer()
        ..writeln('Volume (incl. waste ${_fix(_wastePct * 100, 0)}%):')
        ..writeln('• ${_fix(yd3, 2)} yd³')
        ..writeln('• ${_fix(volWithWaste, 2)} m³')
        ..writeln('Density: ${_fix(_densityKgPerM3, 0)} kg/m³')
        ..writeln('Weight: ${_fix(lb, 2)} lb / ${_fix(kg, 2)} kg')
        ..writeln('Bags: ${_fix(bag60, 0)} (60-lb), ${_fix(bag80, 0)} (80-lb)');
      await Clipboard.setData(ClipboardData(text: text.toString()));
      // (No SnackBar — the button switches to "✓ Copied" briefly.)
    }

    Widget _cell(String label, String value, {bool bold = true}) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF262626),
          border: Border.all(color: Colors.white24, width: 1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                    color: _text, fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
            Text(
              value,
              style: TextStyle(
                color: _accentGreen,
                fontSize: 13,
                fontWeight: bold ? FontWeight.w800 : FontWeight.w700,
              ),
            ),
          ],
        ),
      );
    }

    TextSpan _green(String s) => TextSpan(
          text: s,
          style: const TextStyle(color: _accentGreen, fontWeight: FontWeight.w800),
        );

    Widget _line(TextSpan span) => RichText(text: TextSpan(children: [span]));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // header row with copy
        Row(
          children: [
            const Text('Result',
                style: TextStyle(
                    color: _text, fontWeight: FontWeight.w800, fontSize: 16)),
            const Spacer(),
            _CopyPillButton(onPressed: _copy),
          ],
        ),
        const SizedBox(height: 8),

        _line(const TextSpan(
            text: 'Volume (incl. waste): ',
            style: TextStyle(color: _text, fontSize: 16))),
        const SizedBox(height: 2),
        _line(_green('${_fix(yd3, 2)} cubic yards')),
        const SizedBox(height: 2),
        _line(_green('${_fix(volWithWaste, 2)} cubic meters')),
        const SizedBox(height: 12),

        Text.rich(TextSpan(children: [
          const TextSpan(
              text: 'Using pre-mixed concrete density ',
              style: TextStyle(color: _text)),
          TextSpan(
              text: '${_fix(_densityKgPerM3, 0)} kg/m³',
              style:
                  const TextStyle(color: _accentGreen, fontWeight: FontWeight.w800)),
          const TextSpan(text: '  •  Waste ', style: TextStyle(color: _text)),
          TextSpan(
              text: '${_fix(_wastePct * 100, 0)}%',
              style:
                  const TextStyle(color: _accentGreen, fontWeight: FontWeight.w800)),
          const TextSpan(text: ' :', style: TextStyle(color: _text)),
        ])),
        const SizedBox(height: 6),

        Column(
          children: [
            _cell('Weight needed',
                '${_fix(lb, 2)} lbs  or  ${_fix(kg, 2)} kg'),
            _cell('Using 60-lb bags',
                _roundBagsUp ? _fix(bag60, 0) : _fix(bag60, 2)),
            _cell('Using 80-lb bags',
                _roundBagsUp ? _fix(bag80, 0) : _fix(bag80, 2)),
          ],
        ),
        const SizedBox(height: 6),
        const Text(
          '* Different types of concrete can have different densities.',
          style: TextStyle(color: Colors.white54, fontSize: 11),
        ),
      ],
    );
  }

  // ===== Clear helpers =====
  void _clear(List<TextEditingController> cs, void Function() clearResult) {
    for (final c in cs) {
      c.text = '';
      _errors[c] = null;
    }
    _tubeDiamPairError = null;
    clearResult();
    setState(() {});
  }

  void _clearSlab() =>
      _clear([_slabL, _slabW, _slabH, _slabQty], () => _slabResult = null);
  void _clearCyl() => _clear([_cylD, _cylH, _cylQty], () => _cylResult = null);
  void _clearTube() =>
      _clear([_tubeD1, _tubeD2, _tubeH, _tubeQty], () => _tubeResult = null);
  void _clearCurb() => _clear(
      [_curbDepth, _gutterWidth, _curbHeight, _flagThick, _curbLen, _curbQty],
      () => _curbResult = null);
  void _clearStairs() => _clear(
      [_stRun, _stRise, _stWidth, _stPlatform, _stSteps], () => _stResult = null);

  // ===== Pair layout helper (two fields per row on wide screens) =====
  List<List<Widget>> _chunkPairs(List<Widget> items) {
    final out = <List<Widget>>[];
    for (var i = 0; i < items.length; i += 2) {
      out.add(items.sublist(i, math.min(i + 2, items.length)));
    }
    return out;
  }

  Widget _twoUpGrid(List<Widget> items) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 560;
        if (narrow) {
          return Column(
            children: [
              for (final w in items) ...[w, const SizedBox(height: 10)],
            ],
          );
        }
        final rows = _chunkPairs(items);
        return Column(
          children: [
            for (final r in rows) ...[
              Row(
                children: [
                  Expanded(child: r[0]),
                  if (r.length == 2) ...[
                    const SizedBox(width: 10),
                    Expanded(child: r[1]),
                  ],
                ],
              ),
              const SizedBox(height: 10),
            ],
          ],
        );
      },
    );
  }

  // ===== Density dialog (Profile-style) =====
  Future<void> _editDensityDialog() async {
    final ctrl = TextEditingController(text: _fix(_densityKgPerM3, 0));
    String? err;

    double _previewLbFt3(String t) {
      final v = double.tryParse(t.trim());
      final kgm3 = (v == null || v <= 0) ? _densityKgPerM3 : v;
      return kgm3 * 0.06242796; // kg/m³ -> lb/ft³
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            return AlertDialog(
              insetPadding: EdgeInsets.fromLTRB(
                16,
                MediaQuery.of(ctx).padding.top + 12,
                16,
                16,
              ),
              backgroundColor: _card,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              title: const Text(
                'Set density (kg/m³)',
                style: TextStyle(color: _text, fontWeight: FontWeight.w800),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: ctrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                      signed: false,
                    ),
                    style: const TextStyle(color: _text),
                    decoration: InputDecoration(
                      hintText: 'e.g. 2130',
                      hintStyle: const TextStyle(color: Colors.white38),
                      filled: true,
                      fillColor: const Color(0xFF171717),
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      enabledBorder: OutlineInputBorder(
                        borderSide: BorderSide(color: Colors.white.withOpacity(0.18)),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderSide:
                            BorderSide(color: Colors.white.withOpacity(0.35), width: 1.2),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      errorText: err,
                      errorStyle: const TextStyle(color: _errorRed, fontSize: 11, height: 1.2),
                    ),
                    onChanged: (t) {
                      final v = double.tryParse(t.trim());
                      setLocal(() {
                        err = (v == null || v <= 0) ? 'Enter a value > 0' : null;
                      });
                    },
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '≈ ${_fix(_previewLbFt3(ctrl.text), 0)} lb/ft³',
                    style: const TextStyle(color: _textMuted, fontSize: 12),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Cancel', style: TextStyle(color: Colors.white)),
                ),
                TextButton(
                  onPressed: () {
                    final v = double.tryParse(ctrl.text.trim());
                    if (v == null || v <= 0) {
                      setLocal(() => err = 'Enter a value > 0');
                      return;
                    }
                    Navigator.of(ctx).pop(true);
                  },
                  child: const Text('Save', style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );

    if (ok == true) {
      final v = double.tryParse(ctrl.text.trim());
      if (v != null && v > 0) {
        setState(() => _densityKgPerM3 = v);
      }
    }
  }

  @override
  void dispose() {
    // slab
    _slabL.dispose();
    _slabW.dispose();
    _slabH.dispose();
    _slabQty.dispose();
    // cylinder
    _cylD.dispose();
    _cylH.dispose();
    _cylQty.dispose();
    // tube
    _tubeD1.dispose();
    _tubeD2.dispose();
    _tubeH.dispose();
    _tubeQty.dispose();
    // curb
    _curbDepth.dispose();
    _gutterWidth.dispose();
    _curbHeight.dispose();
    _flagThick.dispose();
    _curbLen.dispose();
    _curbQty.dispose();
    // stairs
    _stRun.dispose();
    _stRise.dispose();
    _stWidth.dispose();
    _stPlatform.dispose();
    _stSteps.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topOptions = Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withOpacity(0.20), width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.40),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Calculator Options',
            style: TextStyle(
              color: _text,
              fontSize: 20,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: 14),

          // Density row
          Row(
            children: [
              Expanded(
                child: Text(
                  'Premix Density: ${_fix(_densityKgPerM3, 0)} kg/m³',
                  style: const TextStyle(
                    color: _textMuted,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton(
                onPressed: _editDensityDialog,
                style: TextButton.styleFrom(
                  backgroundColor: Colors.white.withOpacity(0.08),
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                    side: const BorderSide(color: Colors.white24),
                  ),
                ),
                child: const Text(
                  'Edit',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),

          const SizedBox(height: 12),

          // Waste slider
          Row(
            children: [
              const Text('Waste allowance',
                  style: TextStyle(color: _textMuted, fontSize: 12)),
              const SizedBox(width: 10),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    activeTrackColor: Colors.white,
                    inactiveTrackColor: Colors.white24,
                    thumbColor: Colors.white,
                  ),
                  child: Slider(
                    value: _wastePct,
                    min: 0.0,
                    max: 0.20,
                    divisions: 20,
                    label: '${(_wastePct * 100).round()}%',
                    onChanged: (v) => setState(() => _wastePct = v),
                  ),
                ),
              ),
              SizedBox(
                width: 48,
                child: Text(
                  '${_fix(_wastePct * 100, 0)}%',
                  textAlign: TextAlign.right,
                  style: const TextStyle(color: _text, fontSize: 12),
                ),
              ),
            ],
          ),

          const SizedBox(height: 6),

          // Round switch
          Row(
            children: [
              Switch(
                value: _roundBagsUp,
                onChanged: (v) => setState(() => _roundBagsUp = v),
                activeColor: Colors.white,
              ),
              const SizedBox(width: 6),
              const Text(
                'Round bag counts up',
                style: TextStyle(color: _text, fontSize: 13),
              ),
            ],
          ),
        ],
      ),
    );

    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        elevation: 0,
        title: const Text(
          'Concrete Calculator',
          style: TextStyle(
            color: _text,
            fontWeight: FontWeight.w700,
            fontSize: 22,
            letterSpacing: 0.5,
          ),
        ),
        centerTitle: true,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 18),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        child: Column(
          children: [
            topOptions,
            const SizedBox(height: 24),

            _section(
              icon: Icons.view_in_ar_outlined,
              title: 'Slab / Square / Wall',
              onCalc: _calcSlab,
              onClearAll: _clearSlab,
              result: _slabResult,
              children: [
                _field('Length (l)', _slabL, _slabLUnit,
                    (v) => setState(() => _slabLUnit = v)),
                _field('Width (w)', _slabW, _slabWUnit,
                    (v) => setState(() => _slabWUnit = v)),
                _field('Thickness / Height (h)', _slabH, _slabHUnit,
                    (v) => setState(() => _slabHUnit = v)),
                _qty('Quantity', _slabQty),
              ],
            ),
            const SizedBox(height: 35),

            _section(
              icon: Icons.circle_outlined,
              title: 'Hole / Column / Round',
              onCalc: _calcCyl,
              onClearAll: _clearCyl,
              result: _cylResult,
              children: [
                _field('Diameter (d)', _cylD, _cylDUnit,
                    (v) => setState(() => _cylDUnit = v)),
                _field('Depth / Height (h)', _cylH, _cylHUnit,
                    (v) => setState(() => _cylHUnit = v)),
                _qty('Quantity', _cylQty),
              ],
            ),
            const SizedBox(height: 35),

            _section(
              icon: Icons.blur_circular_rounded,
              title: 'Circular Slab / Tube',
              onCalc: _calcTube,
              onClearAll: _clearTube,
              result: _tubeResult,
              children: [
                _field('Outer Diameter (d1)', _tubeD1, _tubeD1Unit,
                    (v) => setState(() => _tubeD1Unit = v)),
                _field('Inner Diameter (d2)', _tubeD2, _tubeD2Unit,
                    (v) => setState(() => _tubeD2Unit = v)),
                _field('Length / Height (h)', _tubeH, _tubeHUnit,
                    (v) => setState(() => _tubeHUnit = v)),
                if (_tubeDiamPairError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6.0, bottom: 4.0),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        _tubeDiamPairError!,
                        style: const TextStyle(color: _errorRed, fontSize: 12),
                      ),
                    ),
                  ),
                _qty('Quantity', _tubeQty),
              ],
            ),
            const SizedBox(height: 35),

            _section(
              icon: Icons.architecture_rounded,
              title: 'Curb & Gutter Barrier',
              onCalc: _calcCurb,
              onClearAll: _clearCurb,
              result: _curbResult,
              children: [
                _field('Curb Depth', _curbDepth, _curbDepthUnit,
                    (v) => setState(() => _curbDepthUnit = v)),
                _field('Gutter Width', _gutterWidth, _gutterWidthUnit,
                    (v) => setState(() => _gutterWidthUnit = v)),
                _field('Curb Height', _curbHeight, _curbHeightUnit,
                    (v) => setState(() => _curbHeightUnit = v)),
                _field('Flag Thickness', _flagThick, _flagThickUnit,
                    (v) => setState(() => _flagThickUnit = v)),
                _field('Length', _curbLen, _curbLenUnit,
                    (v) => setState(() => _curbLenUnit = v)),
                _qty('Quantity', _curbQty),
              ],
            ),
            const SizedBox(height: 35),

            _section(
              icon: Icons.stairs_rounded,
              title: 'Stairs (approx)',
              onCalc: _calcStairs,
              onClearAll: _clearStairs,
              result: _stResult,
              children: [
                _field('Run', _stRun, _stRunUnit,
                    (v) => setState(() => _stRunUnit = v)),
                _field('Rise', _stRise, _stRiseUnit,
                    (v) => setState(() => _stRiseUnit = v)),
                _field('Width', _stWidth, _stWidthUnit,
                    (v) => setState(() => _stWidthUnit = v)),
                _field('Platform Depth', _stPlatform, _stPlatformUnit,
                    (v) => setState(() => _stPlatformUnit = v)),
                _qty('Number of Steps', _stSteps, decimals: false),
              ],
            ),
            const SizedBox(height: 40),
          ],
        ),
      ),
    );
  }

  // ==== Reusable section container ====
  // Heading OUTSIDE; buttons at the BOTTOM INSIDE.
  Widget _section({
    required IconData icon,
    required String title,
    required VoidCallback onCalc,
    required VoidCallback onClearAll,
    required List<Widget> children,
    required Widget? result,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Heading outside
        Row(
          children: [
            Icon(icon, color: _text, size: 20),
            const SizedBox(width: 8),
            Text(
              title,
              style: const TextStyle(
                  color: _text, fontSize: 18, fontWeight: FontWeight.w800),
            ),
          ],
        ),
        const SizedBox(height: 8),

        // Card with inputs, result, and buttons at the bottom
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            color: _card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _border, width: 1),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x59000000), blurRadius: 10, offset: Offset(0, 5)),
            ],
          ),
          child: Column(
            children: [
              _twoUpGrid(children),
              if (result != null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E1E1E),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white24, width: 1),
                  ),
                  child: result,
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  const Spacer(),
                  OutlinedButton(
                    onPressed: onClearAll,
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Colors.white70, width: 1),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999)),
                      backgroundColor: Colors.white.withOpacity(0.06),
                    ),
                    child: const Text('Clear',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(width: 10),
                  TextButton(
                    onPressed: onCalc,
                    style: TextButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(999)),
                    ),
                    child: const Text('Calculate',
                        style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ==== Small UI bits ====
  Widget _label(String text) => Text(
        text,
        style: const TextStyle(
            color: _textMuted, fontSize: 12, fontWeight: FontWeight.w700),
      );

  Widget _numberInput(
    TextEditingController c, {
    bool decimals = true,
  }) {
    final err = _errors[c];
    final errorBorder = OutlineInputBorder(
      borderSide: const BorderSide(color: _errorRed, width: 1.5),
      borderRadius: BorderRadius.circular(10),
    );

    return TextField(
      controller: c,
      onChanged: (_) {
        if (decimals) {
          _validatePositiveDouble(c);
        } else {
          _validatePositiveInt(c);
        }
      },
      keyboardType:
          const TextInputType.numberWithOptions(decimal: true, signed: false),
      style: const TextStyle(color: _text),
      decoration: InputDecoration(
        isDense: true,
        hintText: '0',
        hintStyle: const TextStyle(color: Colors.white38),
        filled: true,
        fillColor: const Color(0xFF242424),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        enabledBorder: err == null
            ? OutlineInputBorder(
                borderSide: const BorderSide(color: _border, width: 1),
                borderRadius: BorderRadius.circular(10),
              )
            : errorBorder,
        focusedBorder: err == null
            ? OutlineInputBorder(
                borderSide: const BorderSide(color: _border, width: 1.5),
                borderRadius: BorderRadius.circular(10),
              )
            : errorBorder,
        errorText: err,
        errorStyle:
            const TextStyle(color: _errorRed, fontSize: 11, height: 1.2),
      ),
    );
  }

  Widget _unitDropdown(String value, ValueChanged<String> onChanged) {
    String _abbr(String u) => switch (u) {
          'feet' => 'ft',
          'inches' => 'in',
          'yards' => 'yd',
          'meters' => 'm',
          'centimeters' => 'cm',
          'millimeters' => 'mm',
          _ => u,
        };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF242424),
        border: Border.all(color: _border, width: 1),
        borderRadius: BorderRadius.circular(10),
      ),
      child: DropdownButton<String>(
        value: value,
        dropdownColor: _card,
        underline: const SizedBox.shrink(),
        iconEnabledColor: _text,
        style: const TextStyle(color: _text),
        items: _units
            .map((u) =>
                DropdownMenuItem<String>(value: u, child: Text(_abbr(u))))
            .toList(),
        onChanged: (v) {
          if (v != null) onChanged(v);
        },
      ),
    );
  }

  Widget _field(
    String label,
    TextEditingController controller,
    String unit,
    ValueChanged<String> onUnitChanged, {
    bool decimals = true,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label(label),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(child: _numberInput(controller, decimals: decimals)),
            const SizedBox(width: 8),
            _unitDropdown(unit, onUnitChanged),
          ],
        ),
      ],
    );
  }

  Widget _qty(String label, TextEditingController controller,
      {bool decimals = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _label(label),
        const SizedBox(height: 6),
        _numberInput(controller, decimals: decimals),
      ],
    );
  }
}

/// “✓ Copied” micro-interaction pill button (matches Login/Profile style)
class _CopyPillButton extends StatefulWidget {
  const _CopyPillButton({required this.onPressed});
  final Future<void> Function() onPressed;

  @override
  State<_CopyPillButton> createState() => _CopyPillButtonState();
}

class _CopyPillButtonState extends State<_CopyPillButton> {
  bool _copied = false;

  Future<void> _doCopy() async {
    await widget.onPressed();
    if (!mounted) return;
    setState(() => _copied = true);
    await Future.delayed(const Duration(milliseconds: 950));
    if (!mounted) return;
    setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: _copied
            ? Container(
                key: const ValueKey('copied-pill'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.check_rounded, size: 16, color: Colors.white70),
                    SizedBox(width: 6),
                    Text(
                      'Copied',
                      style: TextStyle(
                        color: Colors.white70,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              )
            : TextButton(
                key: const ValueKey('copy-button'),
                onPressed: _doCopy,
                style: TextButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  backgroundColor: Colors.white.withOpacity(0.08),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                    side: const BorderSide(color: Colors.white24),
                  ),
                ),
                child: const Text('Copy',
                    style: TextStyle(fontWeight: FontWeight.w700)),
              ),
      ),
    );
  }
}