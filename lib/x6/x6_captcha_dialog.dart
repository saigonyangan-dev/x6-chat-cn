/// Material 3 GoCaptcha sheet: thumb order, main image, numbered taps.
library;

import 'package:flutter/material.dart';

import 'x6_captcha.dart';
import 'x6_service.dart';
import 'x6_strings.dart';

/// Shows the captcha sheet. Returns true when `/x6h/verify` succeeded.
Future<bool> showX6CaptchaDialog(
  BuildContext context, {
  X6Service? service,
}) async {
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => X6CaptchaSheet(service: service ?? X6Service.instance),
  );
  return ok == true;
}

class X6CaptchaSheet extends StatefulWidget {
  const X6CaptchaSheet({super.key, required this.service});

  final X6Service service;

  @override
  State<X6CaptchaSheet> createState() => _X6CaptchaSheetState();
}

class _X6CaptchaSheetState extends State<X6CaptchaSheet> {
  X6CaptchaChallenge? _challenge;
  String? _error;
  bool _loading = true;
  bool _submitting = false;
  final List<({int x, int y})> _points = [];
  final List<Offset> _markers = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _points.clear();
      _markers.clear();
    });
    try {
      final challenge = await widget.service.captchaChallenge();
      if (!mounted) return;
      setState(() {
        _challenge = challenge;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e is Exception ? e.toString() : X6Strings.captchaLoadFailed;
      });
    }
  }

  void _reset() {
    setState(() {
      _points.clear();
      _markers.clear();
      _error = null;
    });
  }

  Future<void> _onTap(TapDownDetails details, Size size) async {
    final challenge = _challenge;
    if (challenge == null || _submitting) return;
    if (_points.length >= challenge.n) return;
    final mapped = x6MapCaptchaTap(
      tapX: details.localPosition.dx,
      tapY: details.localPosition.dy,
      displayWidth: size.width,
      displayHeight: size.height,
    );
    setState(() {
      _points.add(mapped);
      _markers.add(details.localPosition);
    });
    if (_points.length == challenge.n) {
      await _submit();
    }
  }

  Future<void> _submit() async {
    final challenge = _challenge;
    if (challenge == null) return;
    setState(() => _submitting = true);
    try {
      await widget.service.captchaVerify(
        key: challenge.key,
        dots: x6CaptchaDots(_points),
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = X6Strings.captchaFailed;
      });
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final imageBytes = _challenge == null
        ? null
        : x6DecodeDataUri(_challenge!.image);
    final thumbBytes = _challenge == null
        ? null
        : x6DecodeDataUri(_challenge!.thumb);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 20,
          right: 20,
          bottom: 16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              X6Strings.captchaTitle,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              X6Strings.captchaHint,
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurface.withValues(alpha: 0.7)),
            ),
            const SizedBox(height: 12),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 32),
                child: CircularProgressIndicator(),
              )
            else ...[
              if (thumbBytes != null)
                Image.memory(thumbBytes, height: 48, fit: BoxFit.contain),
              const SizedBox(height: 12),
              if (imageBytes != null)
                AspectRatio(
                  aspectRatio: x6CaptchaImageWidth / x6CaptchaImageHeight,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final size = Size(
                        constraints.maxWidth,
                        constraints.maxHeight,
                      );
                      return GestureDetector(
                        onTapDown: (d) => _onTap(d, size),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Image.memory(
                                imageBytes,
                                fit: BoxFit.fill,
                              ),
                            ),
                            for (var i = 0; i < _markers.length; i++)
                              Positioned(
                                left: _markers[i].dx - 12,
                                top: _markers[i].dy - 12,
                                child: CircleAvatar(
                                  radius: 12,
                                  backgroundColor: cs.primary,
                                  child: Text(
                                    '${i + 1}',
                                    style: TextStyle(
                                      color: cs.onPrimary,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: cs.error)),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                TextButton(
                  onPressed: _loading || _submitting ? null : _reset,
                  child: const Text(X6Strings.captchaReset),
                ),
                TextButton(
                  onPressed: _loading || _submitting ? null : _load,
                  child: const Text(X6Strings.captchaRefresh),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text(X6Strings.cancel),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
