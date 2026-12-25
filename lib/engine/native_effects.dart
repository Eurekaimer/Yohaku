import 'package:flutter/material.dart';

/// Yohaku flat-surface styling layer (no blur shaders or backdrop filters).
abstract final class NativeEffects {
  static const bool easyGlass = false;
  static Future<void> prepare({bool legacy = false}) => Future<void>.value();
}

enum NativeEffect { progressive, glass }

class NativeGlassGroup extends StatelessWidget {
  const NativeGlassGroup({
    super.key,
    required this.child,
    this.enabled = true,
    this.inherit = true,
    this.preserveMemberClip = false,
  });
  final Widget child;
  final bool enabled;
  final bool inherit;
  final bool preserveMemberClip;

  @override
  Widget build(BuildContext context) => child;
}

class NativeScrollEdgeGroup extends StatelessWidget {
  const NativeScrollEdgeGroup({
    super.key,
    required this.child,
    this.enabled = true,
  });
  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context) => child;
}

class NativeGlassMorph {
  const NativeGlassMorph({
    required this.animation,
    required this.radius,
    required this.thickness,
    required this.blur,
  });
  final Animation<double> animation;
  final double radius;
  final double thickness;
  final double blur;

  double get progress =>
      Curves.easeOutCubic.transform(animation.value.clamp(0.0, 1.0));
}

/// Renders a quiet, flat, hairline-bordered paper surface.
class NativeBackdrop extends StatelessWidget {
  const NativeBackdrop({
    super.key,
    required this.effect,
    required this.child,
    this.blur = 0,
    this.plateau = 0,
    this.fromBottom = false,
    this.radius = 8,
    this.thickness = 0,
    this.refractiveIndex = 1.0,
    this.tint = const Color(0x00000000),
    this.activation = 0,
    this.touchPosition = 0.5,
    this.emission = 0,
    this.preserveOptics = false,
    this.morph,
    this.cullUnusedPixels = true,
    this.tightSampling = true,
    this.bypass = false,
    this.optimizedSampling = true,
    this.nativeEdgeBlur = false,
  });

  final NativeEffect effect;
  final Widget child;
  final double blur;
  final double plateau;
  final bool fromBottom;
  final double radius;
  final double thickness;
  final double refractiveIndex;
  final Color tint;
  final double activation;
  final double touchPosition;
  final double emission;
  final bool preserveOptics;
  final NativeGlassMorph? morph;
  final bool cullUnusedPixels;
  final bool tightSampling;
  final bool bypass;
  final bool optimizedSampling;
  final bool nativeEdgeBlur;

  @override
  Widget build(BuildContext context) {
    if (bypass || effect == NativeEffect.progressive) return child;
    final scheme = Theme.of(context).colorScheme;
    final bg = tint.a > 0.05
        ? Color.alphaBlend(
            tint.withValues(alpha: (tint.a * 0.45).clamp(0.0, 0.35)),
            scheme.surfaceContainer,
          )
        : scheme.surfaceContainer;
    final clampedRadius = radius.clamp(0.0, 12.0);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(clampedRadius),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.7),
          width: 0.75,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(clampedRadius),
        child: child,
      ),
    );
  }
}
