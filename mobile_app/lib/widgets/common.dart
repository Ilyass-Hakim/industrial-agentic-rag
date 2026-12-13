import 'package:flutter/material.dart';

import '../data/assistants.dart';
import '../services/app_settings.dart';
import '../services/auth_service.dart';
import '../theme/app_theme.dart';

/// Width past which the text of a screen stops growing, on large screens.
const readableWidth = 920.0;

/// Centers [child] and keeps it at a readable width on large screens.
class ReadableWidth extends StatelessWidget {
  const ReadableWidth({super.key, required this.child, this.maxWidth = readableWidth});

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: context.colors.background,
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: child,
        ),
      ),
    );
  }
}

/// The SmartPlant mark: "sp" on a safety yellow square.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 34});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'SmartPlant',
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        color: AppPalette.yellow,
        child: ExcludeSemantics(
          child: Text(
            'sp',
            style: display(size * 0.6, color: AppPalette.onYellow).copyWith(height: 1),
          ),
        ),
      ),
    );
  }
}

/// Yellow and black diagonal stripes, like hazard tape.
class HazardStripe extends StatelessWidget {
  const HazardStripe({super.key, this.height = 12});

  final double height;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: const CustomPaint(painter: _StripePainter()),
      ),
    );
  }
}

class _StripePainter extends CustomPainter {
  const _StripePainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, Paint()..color = AppPalette.yellow);
    final black = Paint()..color = Colors.black;
    const band = 14.0;
    final h = size.height;
    for (var x = -h; x < size.width + h; x += band * 2) {
      canvas.drawPath(
        Path()
          ..moveTo(x, h)
          ..lineTo(x + band, h)
          ..lineTo(x + band + h, 0)
          ..lineTo(x + h, 0)
          ..close(),
        black,
      );
    }
  }

  @override
  bool shouldRepaint(_StripePainter oldDelegate) => false;
}

/// A square surface with a thick frame, like a sign plate.
class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.color,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.thin = false,
  });

  final Widget child;
  final Color? color;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  /// A light frame, for lists and secondary blocks.
  final bool thin;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Material(
      color: color ?? c.background,
      shape: RoundedRectangleBorder(
        side: thin ? BorderSide(color: c.line, width: 1.5) : BorderSide(color: c.edge, width: 2),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// The large title at the top of a section.
class PageTitle extends StatelessWidget {
  const PageTitle(this.title, {super.key, this.subtitle, this.trailing});

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: display(44))),
              ?trailing,
            ],
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 10),
            Text(subtitle!, style: TextStyle(fontSize: 15.5, color: context.colors.muted, height: 1.4)),
          ],
        ],
      ),
    );
  }
}

/// The header of a section: a narrow title and an optional action.
class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String? subtitle;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: condensed(24, weight: FontWeight.w800))),
              if (actionLabel != null) TextButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ),
          if (subtitle != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(subtitle!, style: TextStyle(fontSize: 14.5, color: context.colors.muted, height: 1.4)),
            ),
        ],
      ),
    );
  }
}

/// A wide main button: black on white, yellow on black.
class AccentButton extends StatelessWidget {
  const AccentButton({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.loading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return FilledButton(
      onPressed: loading ? null : onPressed,
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
      child: loading
          ? SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2, color: c.onInk),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 19),
                  const SizedBox(width: 8),
                ],
                Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
              ],
            ),
    );
  }
}

/// A small square label. Highlighted labels are black on safety yellow.
class Tag extends StatelessWidget {
  const Tag(this.label, {super.key, this.highlight = false});

  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      color: highlight ? AppPalette.yellow : c.surface,
      child: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: highlight ? AppPalette.onYellow : c.text,
        ),
      ),
    );
  }
}

/// The sign of an assistant: its white symbol on its color.
class AssistantSign extends StatelessWidget {
  const AssistantSign(this.assistant, {super.key, this.size = 40});

  final Assistant assistant;
  final double size;

  @override
  Widget build(BuildContext context) {
    final symbol = assistant.roundSign
        ? Container(
            width: size * 0.66,
            height: size * 0.66,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
            child: Icon(assistant.pictogram, size: size * 0.42, color: assistant.color),
          )
        : Icon(assistant.pictogram, size: size * 0.62, color: Colors.white);
    return Semantics(
      label: assistant.title,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        color: assistant.color,
        child: ExcludeSemantics(child: symbol),
      ),
    );
  }
}

/// Shown when a list has nothing to display yet.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 48, color: context.colors.text),
              const SizedBox(height: 16),
              Text(title, textAlign: TextAlign.center, style: condensed(28, weight: FontWeight.w800)),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 15, color: context.colors.muted, height: 1.4),
              ),
              if (action != null) ...[const SizedBox(height: 22), action!],
            ],
          ),
        ),
      ),
    );
  }
}

/// The visitor's photo, or initials on safety yellow when there is none.
class UserAvatar extends StatelessWidget {
  const UserAvatar(this.user, {super.key, this.size = 40});

  final UserAccount user;
  final double size;

  @override
  Widget build(BuildContext context) {
    final initials = Container(
      alignment: Alignment.center,
      color: AppPalette.yellow,
      child: Text(user.initials, style: condensed(size * 0.42, weight: FontWeight.w800, color: AppPalette.onYellow)),
    );
    final url = user.avatarUrl;
    return SizedBox.square(
      dimension: size,
      child: url == null
          ? initials
          : Image.network(url, fit: BoxFit.cover, errorBuilder: (context, error, stackTrace) => initials),
    );
  }
}

/// Switches between the light and dark themes.
class ThemeToggleButton extends StatelessWidget {
  const ThemeToggleButton({super.key, this.color});

  final Color? color;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IconButton(
      tooltip: dark ? 'Thème clair' : 'Thème sombre',
      color: color,
      icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
      onPressed: () => appSettings.setThemeMode(dark ? ThemeMode.light : ThemeMode.dark),
    );
  }
}

const themeChoices = [
  (ThemeMode.light, Icons.light_mode_outlined, 'Clair'),
  (ThemeMode.dark, Icons.dark_mode_outlined, 'Sombre'),
  (ThemeMode.system, Icons.brightness_auto_outlined, 'Système'),
];

/// Light, dark or system theme, as three segments.
class ThemeModeSelector extends StatelessWidget {
  const ThemeModeSelector({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appSettings,
      builder: (context, _) => SegmentedButton<ThemeMode>(
        showSelectedIcon: false,
        segments: [
          for (final (mode, icon, label) in themeChoices)
            ButtonSegment(value: mode, icon: Icon(icon, size: 18), label: Text(label)),
        ],
        selected: {appSettings.themeMode},
        onSelectionChanged: (selection) => appSettings.setThemeMode(selection.first),
      ),
    );
  }
}

/// The look shared by every text field of the app.
InputDecoration fieldDecoration(String label, IconData icon, {Widget? suffix, String? hint}) {
  return InputDecoration(
    labelText: label,
    hintText: hint,
    prefixIcon: Icon(icon, size: 21),
    suffixIcon: suffix,
  );
}

/// Asks the user to confirm an action. Returns true when confirmed.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  required String action,
  bool destructive = false,
}) async {
  final c = context.colors;
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(message, style: TextStyle(color: c.textSoft, height: 1.4)),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          style: TextButton.styleFrom(foregroundColor: c.muted),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: c.danger,
                  foregroundColor: c.isDark ? Colors.black : Colors.white,
                )
              : null,
          child: Text(action),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// "21/11/2026 à 00:14"
String formatDate(DateTime date) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(date.day)}/${two(date.month)}/${date.year} à ${two(date.hour)}:${two(date.minute)}';
}
