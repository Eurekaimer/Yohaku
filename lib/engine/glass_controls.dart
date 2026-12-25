import 'dart:async';

import 'package:flutter/material.dart';

import 'app_haptics.dart';

/// Minimal flat switch control used by reader settings panels.
class AppGlassSwitch extends StatelessWidget {
  const AppGlassSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    required this.activeColor,
    required this.inactiveColor,
    required this.thumbColor,
    this.style,
    this.reduceMotion = false,
    this.haptics = true,
  });

  final bool value;
  final bool reduceMotion;
  final bool haptics;
  final FutureOr<void> Function(bool)? onChanged;
  final Color activeColor;
  final Color inactiveColor;
  final Color thumbColor;
  final Object? style;

  @override
  Widget build(BuildContext context) {
    return Switch(
      value: value,
      activeTrackColor: activeColor,
      inactiveTrackColor: inactiveColor,
      thumbColor: WidgetStateProperty.all(thumbColor),
      onChanged: onChanged == null
          ? null
          : (next) {
              if (haptics) AppHaptics.play(context, HapticCue.selection);
              onChanged!(next);
            },
    );
  }
}

class AppGlassSlider extends StatelessWidget {
  const AppGlassSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.onChangeStart,
    this.onChangeEnd,
    this.min = 0,
    this.max = 1,
    this.divisions,
    this.haptics = true,
    this.compact = false,
    required this.activeColor,
    required this.inactiveColor,
    required this.thumbColor,
    this.style,
    this.reduceMotion = false,
  });

  final double value;
  final double min;
  final double max;
  final int? divisions;
  final bool haptics;
  final bool compact;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;
  final Color activeColor;
  final Color inactiveColor;
  final Color thumbColor;
  final Object? style;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    return SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: 2.5,
        activeTrackColor: activeColor,
        inactiveTrackColor: inactiveColor,
        thumbColor: thumbColor,
        overlayShape: SliderComponentShape.noOverlay,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
      ),
      child: Slider(
        value: value.clamp(min, max),
        min: min,
        max: max,
        divisions: divisions,
        onChanged: onChanged,
        onChangeStart: onChangeStart,
        onChangeEnd: onChangeEnd,
      ),
    );
  }
}

class AppGlassSegments<T extends Object> extends StatelessWidget {
  const AppGlassSegments({
    super.key,
    required this.groupValue,
    required this.children,
    required this.onValueChanged,
    this.style,
    this.pillStyle,
    required this.foregroundColor,
    this.disabledChildren = const {},
    this.haptics = true,
  });

  final T? groupValue;
  final bool haptics;
  final Map<T, Widget> children;
  final ValueChanged<T?> onValueChanged;
  final Set<T> disabledChildren;
  final Object? style;
  final Object? pillStyle;
  final Color foregroundColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final keys = children.keys.toList(growable: false);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: scheme.outlineVariant, width: 0.75),
      ),
      child: Row(
        children: [
          for (var i = 0; i < keys.length; i++)
            Expanded(
              child: _SegmentCell<T>(
                value: keys[i],
                selected: keys[i] == groupValue,
                disabled: disabledChildren.contains(keys[i]),
                foregroundColor: foregroundColor,
                accentColor: scheme.primary,
                showLeftDivider: i > 0,
                dividerColor: scheme.outlineVariant,
                onTap: () {
                  if (disabledChildren.contains(keys[i])) return;
                  if (haptics && keys[i] != groupValue) {
                    AppHaptics.play(context, HapticCue.selection);
                  }
                  onValueChanged(keys[i]);
                },
                child: children[keys[i]]!,
              ),
            ),
        ],
      ),
    );
  }
}

class _SegmentCell<T> extends StatelessWidget {
  const _SegmentCell({
    required this.value,
    required this.selected,
    required this.disabled,
    required this.foregroundColor,
    required this.accentColor,
    required this.showLeftDivider,
    required this.dividerColor,
    required this.onTap,
    required this.child,
  });

  final T value;
  final bool selected;
  final bool disabled;
  final Color foregroundColor;
  final Color accentColor;
  final bool showLeftDivider;
  final Color dividerColor;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: disabled ? null : onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? accentColor.withValues(alpha: 0.12) : Colors.transparent,
          border: showLeftDivider
              ? Border(left: BorderSide(color: dividerColor, width: 0.75))
              : null,
        ),
        child: DefaultTextStyle.merge(
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: disabled
                ? foregroundColor.withValues(alpha: 0.35)
                : (selected ? accentColor : foregroundColor.withValues(alpha: 0.78)),
          ),
          child: child,
        ),
      ),
    );
  }
}
