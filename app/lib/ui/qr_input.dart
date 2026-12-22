/// QR input: two views in the same box, switched with the toggle at the top right.
///   Camera: live view; only a single code inside the target frame is read.
///   Manual: the QR text is typed (for the simulator / devices without a camera).
/// The camera is tried first; if the device has no camera it switches to Manual by itself.
library;

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'theme.dart';

enum _Mode { camera, manual }

class QrInput extends StatefulWidget {
  final ValueChanged<String> onQr;

  /// Hint in the camera view, e.g. "Point the camera at the QR code of the equipment for Alice Carter".
  final String cameraHint;

  /// Title in the manual view, e.g. "Type the QR code of the equipment for Alice Carter".
  final String manualHint;

  /// Demo codes that are typed into the field when tapped in the manual view:
  /// (text, valid). Saving still happens with "Save".
  final List<(String, bool)> demoCodes;

  const QrInput({
    super.key,
    required this.onQr,
    required this.cameraHint,
    required this.manualHint,
    this.demoCodes = const [],
  });

  @override
  State<QrInput> createState() => QrInputState();
}

class QrInputState extends State<QrInput> {
  final _text = TextEditingController();
  MobileScannerController? _camera;
  _Mode _mode = _Mode.camera;
  bool _noCamera = false;
  String? _lastRead;
  DateTime _lastReadAt = DateTime(2000);

  @override
  void initState() {
    super.initState();
    _startCamera();
  }

  void _startCamera() {
    _camera = MobileScannerController(
      formats: const [BarcodeFormat.qrCode],
      detectionSpeed: DetectionSpeed.normal,
    );
  }

  void _stopCamera() {
    _camera?.dispose();
    _camera = null;
  }

  @override
  void dispose() {
    _stopCamera();
    _text.dispose();
    super.dispose();
  }

  void _pickMode(_Mode m) {
    if (m == _mode) return;
    if (m == _Mode.camera && _noCamera) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('The camera is not available on this device.')));
      return;
    }
    setState(() {
      _mode = m;
      if (m == _Mode.camera) {
        _startCamera();
      } else {
        _stopCamera();
      }
    });
  }

  /// The camera could not start (simulator, or no permission): switch to Manual.
  void _cameraFailed() {
    if (!mounted || _noCamera) return;
    setState(() {
      _noCamera = true;
      _mode = _Mode.manual;
      _stopCamera();
    });
  }

  void _detected(BarcodeCapture c) {
    // If there is more than one code in the window, it is unclear which one
    // is meant; rather than a wrong operation, we read none of them.
    if (c.barcodes.length != 1) return;
    final value = c.barcodes.first.rawValue;
    if (value == null) return;
    // Don't record again and again while the same code stays in view.
    final now = DateTime.now();
    if (value == _lastRead && now.difference(_lastReadAt).inMilliseconds < 2500) {
      _lastReadAt = now;
      return;
    }
    _lastRead = value;
    _lastReadAt = now;
    widget.onQr(value);
  }

  void _submitManual() {
    final v = _text.text.trim();
    if (v.isEmpty) return;
    widget.onQr(v);
    _text.clear();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final y = Surfaces.of(context);
    final camera = _mode == _Mode.camera && _camera != null;
    // Inside a light grey card: the title and the Camera/Manual toggle on top,
    // the camera view (or manual entry) in the middle, the hint at the bottom.
    return Container(
      decoration: BoxDecoration(color: y.card, borderRadius: BorderRadius.circular(24)),
      padding: const EdgeInsets.all(10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 0, 0, 10),
          child: Row(children: [
            Expanded(
              child: Text(camera ? 'Scan QR' : 'Type QR code',
                  style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            ),
            _ModeToggle(mode: _mode, noCamera: _noCamera, onPick: _pickMode),
          ]),
        ),
        Expanded(
          child: camera
              ? ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Stack(fit: StackFit.expand, children: [
                    LayoutBuilder(builder: (context, k) {
                      // Only a code inside the white frame is read; another QR
                      // sitting next to it cannot create an operation by mistake.
                      final side = frameSide(k.biggest);
                      final window = Rect.fromCenter(
                          center: k.biggest.center(Offset.zero), width: side, height: side);
                      return MobileScanner(
                        controller: _camera!,
                        scanWindow: window,
                        onDetect: _detected,
                        errorBuilder: (context, error) {
                          WidgetsBinding.instance.addPostFrameCallback((_) => _cameraFailed());
                          return ColoredBox(color: y.line);
                        },
                      );
                    }),
                    const _Frame(),
                  ]),
                )
              : _Manual(
                  title: widget.manualHint,
                  noCamera: _noCamera,
                  text: _text,
                  demoCodes: widget.demoCodes,
                  onSubmit: _submitManual,
                ),
        ),
        if (camera)
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 10, 6, 2),
            child: Text(widget.cameraHint,
                style: t.textTheme.bodyMedium?.copyWith(height: 1.3, color: t.colorScheme.onSurface)),
          ),
      ]),
    );
  }
}

/// The Camera / Manual toggle at the top right.
class _ModeToggle extends StatelessWidget {
  final _Mode mode;
  final bool noCamera;
  final ValueChanged<_Mode> onPick;
  const _ModeToggle({required this.mode, required this.noCamera, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    Widget option(_Mode m, String label, IconData icon, {bool faded = false}) {
      final selected = m == mode;
      return Semantics(
        button: true,
        selected: selected,
        child: GestureDetector(
          onTap: () => onPick(m),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(
              color: selected ? t.colorScheme.primary : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Opacity(
              opacity: faded ? 0.4 : 1,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 14, color: selected ? t.colorScheme.onPrimary : t.colorScheme.onSurface),
                const SizedBox(width: 4),
                Text(label,
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: selected ? t.colorScheme.onPrimary : t.colorScheme.onSurface)),
              ]),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: t.colorScheme.surface,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        option(_Mode.camera, 'Camera', Icons.photo_camera_outlined, faded: noCamera),
        option(_Mode.manual, 'Manual', Icons.keyboard_outlined),
      ]),
    );
  }
}

/// Manual entry view: title, text field + Save, demo codes.
class _Manual extends StatelessWidget {
  final String title;
  final bool noCamera;
  final TextEditingController text;
  final List<(String, bool)> demoCodes;
  final VoidCallback onSubmit;
  const _Manual({
    required this.title,
    required this.noCamera,
    required this.text,
    required this.demoCodes,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final y = Surfaces.of(context);
    return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(6, 2, 6, 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: t.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600, height: 1.3)),
          if (noCamera) ...[
            const SizedBox(height: 2),
            Text('This device has no camera',
                style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
          ],
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
            decoration: ShapeDecoration(
              color: y.background,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: t.colorScheme.primary, width: 1.4),
              ),
            ),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: text,
                  autocorrect: false,
                  textCapitalization: TextCapitalization.none,
                  style: const TextStyle(fontFamily: 'Menlo', fontSize: 15),
                  decoration: InputDecoration(
                    // It should not look like a real value: faded, with an "e.g." prefix.
                    hintText: 'e.g. EQP-E1-18',
                    hintStyle: TextStyle(color: t.colorScheme.onSurfaceVariant.withValues(alpha: 0.55)),
                    filled: false,
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  ),
                  onSubmitted: (_) => onSubmit(),
                ),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 38),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
                onPressed: onSubmit,
                child: const Text('Save'),
              ),
            ]),
          ),
          if (demoCodes.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text('DEMO CODES',
                style: t.textTheme.labelSmall?.copyWith(
                    color: t.colorScheme.onSurfaceVariant, fontWeight: FontWeight.w700, letterSpacing: 0.6)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final (code, valid) in demoCodes)
                InkWell(
                  borderRadius: BorderRadius.circular(9),
                  // Only fills the text field; saving happens with "Save".
                  onTap: () => text
                    ..text = code
                    ..selection = TextSelection.collapsed(offset: code.length),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    decoration: BoxDecoration(
                      color: y.background,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: valid ? y.line : Palette.rejected.withValues(alpha: 0.4)),
                    ),
                    child: Text(code,
                        style: TextStyle(
                            fontFamily: 'Menlo',
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: valid ? t.colorScheme.onSurface : Palette.rejected)),
                  ),
                ),
            ]),
          ],
        ]),
    );
  }
}

/// Side length of the target frame. The scan window uses the same value:
/// only a QR inside the frame is read.
double frameSide(Size area) =>
    (area.width < area.height ? area.width : area.height) * 0.62;

/// The target frame over the camera view (corners only, thin).
class _Frame extends StatelessWidget {
  const _Frame();
  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: LayoutBuilder(builder: (context, k) {
        final side = frameSide(k.biggest);
        return Center(
          child: CustomPaint(size: Size.square(side), painter: _Corners()),
        );
      }),
    );
  }
}

class _Corners extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    final p = Paint()
      ..color = Colors.white.withValues(alpha: 0.95)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    final u = s.width * 0.22, r = s.width * 0.1;
    final w = s.width, h = s.height;
    Path corner(Offset a, Offset k, Offset b) => Path()
      ..moveTo(a.dx, a.dy)
      ..lineTo(k.dx + (a.dx - k.dx).sign * r, k.dy + (a.dy - k.dy).sign * r)
      ..quadraticBezierTo(k.dx, k.dy, k.dx + (b.dx - k.dx).sign * r, k.dy + (b.dy - k.dy).sign * r)
      ..lineTo(b.dx, b.dy);
    c.drawPath(corner(Offset(0, u), Offset.zero, Offset(u, 0)), p);
    c.drawPath(corner(Offset(w - u, 0), Offset(w, 0), Offset(w, u)), p);
    c.drawPath(corner(Offset(w, h - u), Offset(w, h), Offset(w - u, h)), p);
    c.drawPath(corner(Offset(u, h), Offset(0, h), Offset(0, h - u)), p);
  }

  @override
  bool shouldRepaint(_Corners old) => false;
}
