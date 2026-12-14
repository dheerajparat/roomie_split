import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

/// Custom in-app document/receipt scanner screen with viewfinder frame,
/// corner brackets, animated laser scan beam, torch toggle, and gallery picker.
class ReceiptScannerScreen extends StatefulWidget {
  const ReceiptScannerScreen({super.key});

  static Future<XFile?> open(BuildContext context) {
    return Navigator.of(context).push<XFile>(
      MaterialPageRoute<XFile>(
        fullscreenDialog: true,
        builder: (_) => const ReceiptScannerScreen(),
      ),
    );
  }

  @override
  State<ReceiptScannerScreen> createState() => _ReceiptScannerScreenState();
}

class _ReceiptScannerScreenState extends State<ReceiptScannerScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  CameraController? _controller;
  List<CameraDescription> _cameras = const [];
  int _cameraIndex = 0;
  bool _initializing = true;
  bool _capturing = false;
  bool _flashOn = false;
  String? _errorMessage;
  XFile? _capturedFile;

  late final AnimationController _beamController;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _beamController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat(reverse: true);
    _initCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _beamController.dispose();
    _controller?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final cam = _controller;
    if (cam == null || !cam.value.isInitialized) return;
    if (state == AppLifecycleState.inactive) {
      cam.dispose();
      _controller = null;
    } else if (state == AppLifecycleState.resumed && _capturedFile == null) {
      _startController(_cameras[_cameraIndex]);
    }
  }

  Future<void> _initCamera() async {
    setState(() {
      _initializing = true;
      _errorMessage = null;
    });
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        if (!mounted) return;
        setState(() {
          _initializing = false;
          _errorMessage = 'No camera detected on this device.';
        });
        return;
      }
      final backIdx = _cameras.indexWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
      );
      _cameraIndex = backIdx >= 0 ? backIdx : 0;
      await _startController(_cameras[_cameraIndex]);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _errorMessage =
            'Camera access unavailable. Allow camera permission or pick from Gallery.';
      });
    }
  }

  Future<void> _startController(CameraDescription desc) async {
    final old = _controller;
    _controller = null;
    await old?.dispose();

    final next = CameraController(
      desc,
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );
    try {
      await next.initialize();
      try {
        await next.setFlashMode(FlashMode.off);
      } catch (_) {}
      if (!mounted) {
        await next.dispose();
        return;
      }
      setState(() {
        _controller = next;
        _initializing = false;
        _flashOn = false;
        _errorMessage = null;
      });
    } catch (e) {
      await next.dispose();
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _errorMessage =
            'Could not start camera preview. Allow camera permission or pick a photo from Gallery.';
      });
    }
  }

  Future<void> _toggleFlash() async {
    final cam = _controller;
    if (cam == null || !cam.value.isInitialized) return;
    final nextMode = _flashOn ? FlashMode.off : FlashMode.torch;
    try {
      await cam.setFlashMode(nextMode);
      if (mounted) {
        setState(() => _flashOn = !_flashOn);
      }
    } catch (_) {}
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2 || _capturing) return;
    _cameraIndex = (_cameraIndex + 1) % _cameras.length;
    setState(() => _initializing = true);
    await _startController(_cameras[_cameraIndex]);
  }

  Future<void> _capture() async {
    final cam = _controller;
    if (cam == null || !cam.value.isInitialized || _capturing) return;
    setState(() => _capturing = true);
    try {
      if (_flashOn) {
        try {
          await cam.setFlashMode(FlashMode.off);
        } catch (_) {}
      }
      final file = await cam.takePicture();
      if (!mounted) return;
      setState(() => _capturedFile = file);
      // Let the user see the post-capture laser scan animation briefly
      await Future<void>.delayed(const Duration(milliseconds: 650));
      if (!mounted) return;
      Navigator.of(context).pop(file);
    } catch (e) {
      if (!mounted) return;
      setState(() => _capturing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not capture photo. Please try again.'),
        ),
      );
    }
  }

  Future<void> _pickFromGallery() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 2048,
        imageQuality: 92,
      );
      if (picked != null && mounted) {
        Navigator.of(context).pop(picked);
      }
    } catch (_) {}
  }

  Future<void> _fallbackSystemCamera() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: 2048,
        imageQuality: 92,
      );
      if (picked != null && mounted) {
        Navigator.of(context).pop(picked);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final hasLiveCam =
        _controller != null &&
        _controller!.value.isInitialized &&
        _capturedFile == null;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1. Live camera preview OR captured photo preview OR fallback UI
          if (_capturedFile != null && !kIsWeb)
            Image.file(File(_capturedFile!.path), fit: BoxFit.cover)
          else if (hasLiveCam)
            _FullScreenCameraPreview(controller: _controller!)
          else if (_initializing)
            const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: Colors.white),
                  SizedBox(height: 14),
                  Text(
                    'Starting scanner camera...',
                    style: TextStyle(
                      color: Colors.white70,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            )
          else
            Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.no_photography_rounded,
                      size: 56,
                      color: Colors.white.withValues(alpha: 0.7),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      _errorMessage ?? 'Camera unavailable',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      alignment: WrapAlignment.center,
                      children: [
                        FilledButton.icon(
                          onPressed: _initCamera,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Retry Camera'),
                        ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white38),
                          ),
                          onPressed: _pickFromGallery,
                          icon: const Icon(Icons.photo_library_rounded),
                          label: const Text('Gallery'),
                        ),
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white70,
                          ),
                          onPressed: _fallbackSystemCamera,
                          icon: const Icon(Icons.camera_alt_outlined),
                          label: const Text('System Camera'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

          // 2. Scanner viewfinder overlay & animated laser beam
          if (hasLiveCam || _capturedFile != null)
            Positioned.fill(
              child: IgnorePointer(
                child: _ScannerOverlay(
                  animation: _beamController,
                  accentColor: accent,
                  isCaptured: _capturedFile != null,
                ),
              ),
            ),

          // 3. Top AppBar Controls
          SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Row(
                  children: [
                    _CircleGlassButton(
                      icon: Icons.close_rounded,
                      tooltip: 'Close',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Smart Bill Scanner',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            _capturedFile != null
                                ? 'Scanning receipt details...'
                                : 'Align bill or UPI receipt inside the frame',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (hasLiveCam)
                      _CircleGlassButton(
                        icon: _flashOn
                            ? Icons.flash_on_rounded
                            : Icons.flash_off_rounded,
                        tooltip: 'Toggle Flash',
                        onTap: _toggleFlash,
                        active: _flashOn,
                        accentColor: accent,
                      ),
                  ],
                ),
              ),
            ),
          ),

          // 4. Bottom Controls (Gallery, Capture, Switch Camera)
          if (_capturedFile == null)
            SafeArea(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: const Text(
                          'Auto-detects merchant, ₹ amount, date & category',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          _CircleGlassButton(
                            icon: Icons.photo_library_rounded,
                            tooltip: 'Pick from Gallery',
                            size: 52,
                            onTap: _capturing ? null : _pickFromGallery,
                          ),
                          GestureDetector(
                            onTap: (hasLiveCam && !_capturing) ? _capture : null,
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 180),
                              width: 78,
                              height: 78,
                              padding: const EdgeInsets.all(5),
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: hasLiveCam ? accent : Colors.white38,
                                  width: 4,
                                ),
                                boxShadow: hasLiveCam
                                    ? [
                                        BoxShadow(
                                          color: accent.withValues(alpha: 0.45),
                                          blurRadius: 18,
                                          spreadRadius: 2,
                                        ),
                                      ]
                                    : null,
                              ),
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: _capturing
                                      ? accent
                                      : (hasLiveCam
                                            ? Colors.white
                                            : Colors.white30),
                                ),
                                child: _capturing
                                    ? const Padding(
                                        padding: EdgeInsets.all(18),
                                        child: CircularProgressIndicator(
                                          strokeWidth: 3,
                                          color: Colors.white,
                                        ),
                                      )
                                    : Icon(
                                        Icons.document_scanner_rounded,
                                        color: hasLiveCam
                                            ? Colors.black87
                                            : Colors.white54,
                                        size: 30,
                                      ),
                              ),
                            ),
                          ),
                          _CircleGlassButton(
                            icon: _cameras.length > 1
                                ? Icons.cameraswitch_rounded
                                : Icons.camera_alt_outlined,
                            tooltip: _cameras.length > 1
                                ? 'Switch Camera'
                                : 'System Camera',
                            size: 52,
                            onTap: _capturing
                                ? null
                                : (_cameras.length > 1
                                      ? _switchCamera
                                      : _fallbackSystemCamera),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _FullScreenCameraPreview extends StatelessWidget {
  final CameraController controller;
  const _FullScreenCameraPreview({required this.controller});

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    var scale = size.aspectRatio * controller.value.aspectRatio;
    if (scale < 1) scale = 1 / scale;
    return Transform.scale(
      scale: scale,
      child: Center(child: CameraPreview(controller)),
    );
  }
}

class _CircleGlassButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final double size;
  final bool active;
  final Color? accentColor;

  const _CircleGlassButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.size = 44,
    this.active = false,
    this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active
            ? (accentColor ?? Colors.teal).withValues(alpha: 0.85)
            : Colors.black54,
        shape: const CircleBorder(side: BorderSide(color: Colors.white24)),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(icon, color: Colors.white, size: size * 0.48),
          ),
        ),
      ),
    );
  }
}

class _ScannerOverlay extends StatelessWidget {
  final Animation<double> animation;
  final Color accentColor;
  final bool isCaptured;

  const _ScannerOverlay({
    required this.animation,
    required this.accentColor,
    required this.isCaptured,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth * 0.84;
        final height = (constraints.maxHeight * 0.52).clamp(240.0, 440.0);
        final rect = Rect.fromCenter(
          center: Offset(constraints.maxWidth / 2, constraints.maxHeight * 0.46),
          width: width,
          height: height,
        );

        return Stack(
          children: [
            CustomPaint(
              size: constraints.biggest,
              painter: _ViewfinderPainter(
                window: rect,
                accentColor: accentColor,
              ),
            ),
            Positioned.fromRect(
              rect: rect,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: AnimatedBuilder(
                  animation: animation,
                  builder: (context, _) {
                    return Align(
                      alignment: Alignment(0, -1 + (animation.value * 2)),
                      child: Container(
                        height: isCaptured ? 5 : 3.5,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              accentColor.withValues(alpha: 0.05),
                              accentColor,
                              Colors.white.withValues(alpha: 0.9),
                              accentColor,
                              accentColor.withValues(alpha: 0.05),
                            ],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: accentColor.withValues(alpha: 0.75),
                              blurRadius: 16,
                              spreadRadius: 3,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ViewfinderPainter extends CustomPainter {
  final Rect window;
  final Color accentColor;

  _ViewfinderPainter({required this.window, required this.accentColor});

  @override
  void paint(Canvas canvas, Size size) {
    final outer = Path()..addRect(Offset.zero & size);
    final inner = Path()
      ..addRRect(RRect.fromRectAndRadius(window, const Radius.circular(20)));
    final mask = Path.combine(PathOperation.difference, outer, inner);
    canvas.drawPath(
      mask,
      Paint()..color = Colors.black.withValues(alpha: 0.56),
    );

    // Subtle border
    canvas.drawRRect(
      RRect.fromRectAndRadius(window, const Radius.circular(20)),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.28)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    // Glowing corner brackets
    final bracketPaint = Paint()
      ..color = accentColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;

    const len = 28.0;
    const r = 20.0;
    final l = window.left;
    final t = window.top;
    final ri = window.right;
    final b = window.bottom;

    // Top-left
    canvas.drawPath(
      Path()
        ..moveTo(l, t + len)
        ..lineTo(l, t + r)
        ..arcToPoint(Offset(l + r, t), radius: const Radius.circular(r))
        ..lineTo(l + len, t),
      bracketPaint,
    );
    // Top-right
    canvas.drawPath(
      Path()
        ..moveTo(ri - len, t)
        ..lineTo(ri - r, t)
        ..arcToPoint(Offset(ri, t + r), radius: const Radius.circular(r))
        ..lineTo(ri, t + len),
      bracketPaint,
    );
    // Bottom-left
    canvas.drawPath(
      Path()
        ..moveTo(l, b - len)
        ..lineTo(l, b - r)
        ..arcToPoint(Offset(l + r, b), radius: const Radius.circular(r), clockwise: false)
        ..lineTo(l + len, b),
      bracketPaint,
    );
    // Bottom-right
    canvas.drawPath(
      Path()
        ..moveTo(ri - len, b)
        ..lineTo(ri - r, b)
        ..arcToPoint(Offset(ri, b - r), radius: const Radius.circular(r), clockwise: false)
        ..lineTo(ri, b - len),
      bracketPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _ViewfinderPainter oldDelegate) =>
      oldDelegate.window != window || oldDelegate.accentColor != accentColor;
}
