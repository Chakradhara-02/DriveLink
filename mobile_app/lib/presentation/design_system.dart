import 'package:material_ui/material_ui.dart';

abstract final class DriveColors {
  static const background = Color(0xFF121417);
  static const panel = Color(0xFF1B1E22);
  static const raised = Color(0xFF25292E);
  static const line = Color(0xFF383E46);
  static const blue = Color(0xFFA5D7EB);
  static const electric = Color(0xFF80BFD8);
  static const ice = Color(0xFFD1E3EB);
  static const bright = Color(0xFFF1F5FC);
  static const muted = Color(0xFF9FADBF);
  static const green = Color(0xFF6FE3B4);
  static const amber = Color(0xFFF0B76F);
  static const red = Color(0xFFF78087);
}

ThemeData driveTheme() {
  final colors =
      ColorScheme.fromSeed(
        seedColor: DriveColors.electric,
        brightness: Brightness.dark,
      ).copyWith(
        primary: DriveColors.blue,
        onPrimary: DriveColors.background,
        surface: DriveColors.panel,
        onSurface: DriveColors.bright,
        onSurfaceVariant: DriveColors.muted,
        outline: DriveColors.line,
      );
  return ThemeData(
    fontFamily: 'Roboto',
    colorScheme: colors,
    scaffoldBackgroundColor: DriveColors.background,
    visualDensity: VisualDensity.standard,
    appBarTheme: const AppBarTheme(
      backgroundColor: DriveColors.background,
      foregroundColor: DriveColors.bright,
      scrolledUnderElevation: 0,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: DriveColors.background,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: DriveColors.blue,
        foregroundColor: DriveColors.background,
        minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: DriveColors.ice,
        minimumSize: const Size(48, 48),
        side: const BorderSide(color: DriveColors.line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
  );
}

class Panel extends StatelessWidget {
  const Panel({
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.color = DriveColors.panel,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: DriveColors.line),
      ),
      child: child,
    );
  }
}

class StatusPill extends StatelessWidget {
  const StatusPill(this.label, {this.color = DriveColors.blue, super.key});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .12),
        border: Border.all(color: color.withValues(alpha: .25)),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.circle, size: 7, color: color),
          const SizedBox(width: 7),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class PageFrame extends StatelessWidget {
  const PageFrame({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final gutter = box.maxWidth < 480 ? 18.0 : 28.0;
        return CustomScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          slivers: [
            SliverToBoxAdapter(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1140),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(gutter, gutter, gutter, 28),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: children,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {this.subtitle, super.key});

  final String text;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          text,
          style: theme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
            letterSpacing: -.7,
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 5),
          Text(subtitle!, style: const TextStyle(color: DriveColors.muted)),
        ],
      ],
    );
  }
}

class BrandMark extends StatelessWidget {
  const BrandMark({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: DriveColors.electric,
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Padding(
            padding: EdgeInsets.all(7),
            child: Icon(
              Icons.route_rounded,
              color: DriveColors.background,
              size: 20,
            ),
          ),
        ),
        const SizedBox(width: 9),
        const Text(
          'DriveLink',
          style: TextStyle(
            fontSize: 19,
            fontWeight: FontWeight.w900,
            letterSpacing: -.45,
          ),
        ),
      ],
    );
  }
}
