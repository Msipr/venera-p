import 'dart:async';
import 'package:desktop_webview_window/desktop_webview_window.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flex_seed_scheme/flex_seed_scheme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/pages/auth_page.dart';
import 'package:venera/pages/main_page.dart';
import 'package:venera/utils/io.dart';
import 'package:window_manager/window_manager.dart';
import 'components/components.dart';
import 'components/window_frame.dart';
import 'foundation/app.dart';
import 'foundation/appdata.dart';
import 'foundation/desktop_session.dart';
import 'foundation/system_ui_controller.dart';
import 'foundation/tab_system.dart';
import 'headless.dart';
import 'init.dart';
import 'components/gesture_buttons.dart';
import 'foundation/theme_system.dart';
import 'components/text_theme_scale.dart';

void main(List<String> args) {
  if (args.contains('--headless')) {
    runHeadlessMode(args);
    return;
  }
  if (runWebViewTitleBarWidget(args)) return;
  overrideIO(() {
    runZonedGuarded(
      () async {
        WidgetsFlutterBinding.ensureInitialized();
        await init();
        runApp(const MyApp());
        if (App.isDesktop) {
          await windowManager.ensureInitialized();
          windowManager.waitUntilReadyToShow().then((_) async {
            await windowManager.setTitleBarStyle(
              TitleBarStyle.hidden,
              windowButtonVisibility: App.isMacOS,
            );
            if (App.isLinux) {
              await windowManager.setBackgroundColor(Colors.transparent);
            }
            await windowManager.setMinimumSize(const Size(500, 600));
            var placement = await WindowPlacement.loadFromFile();
            if (App.isLinux) {
              await windowManager.show();
              await placement.applyToWindow();
            } else {
              await placement.applyToWindow();
              await windowManager.show();
            }

            WindowPlacement.loop();
          });
        }
      },
      (error, stack) {
        Log.error("Unhandled Exception", error, stack);
      },
    );
  });
}

class MyApp extends StatefulWidget {
  const MyApp({
    super.key,
    @visibleForTesting this.skipBackgroundServices = false,
  });

  final bool skipBackgroundServices;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  void _onAppSettingsChanged() {
    if (App.isMobile) {
      SystemUiController.syncSystemUi();
    }
  }

  @override
  void initState() {
    App.registerForceRebuild(forceRebuild);
    SystemUiController.applyAppMode();
    appdata.settings.addListener(_onAppSettingsChanged);
    WidgetsBinding.instance.addObserver(this);
    if (!widget.skipBackgroundServices) {
      checkUpdates();
    }
    super.initState();
  }

  @override
  void dispose() {
    appdata.settings.removeListener(_onAppSettingsChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool isAuthPageActive = false;

  OverlayEntry? hideContentOverlay;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (DesktopSessionManager.instance.isMultiDesktopSessionActive) {
        DesktopSessionManager.instance.flushSave();
      } else {
        TabSessionManager.instance.flushSave();
      }
    }
    if (state == AppLifecycleState.resumed &&
        App.isMobile &&
        (appdata.settings.fullscreenMode ||
            SystemUiController.isReaderImmersiveActive)) {
      SystemUiController.syncSystemUi(force: true);
    }
    if (!App.isMobile || !appdata.settings['authorizationRequired']) {
      return;
    }
    if (state == AppLifecycleState.inactive && hideContentOverlay == null) {
      hideContentOverlay = OverlayEntry(
        builder: (context) {
          return Positioned.fill(
            child: Container(
              width: double.infinity,
              height: double.infinity,
              color: App.rootContext.colorScheme.surface,
            ),
          );
        },
      );
      Overlay.of(App.rootContext).insert(hideContentOverlay!);
    } else if (hideContentOverlay != null &&
        state == AppLifecycleState.resumed) {
      hideContentOverlay!.remove();
      hideContentOverlay = null;
    }
    if (state == AppLifecycleState.hidden &&
        !isAuthPageActive &&
        !IO.isSelectingFiles) {
      isAuthPageActive = true;
      App.rootContext.to(
        () => AuthPage(
          onSuccessfulAuth: () {
            App.rootContext.pop();
            isAuthPageActive = false;
          },
        ),
      );
    }
    super.didChangeAppLifecycleState(state);
  }

  void forceRebuild() {
    void rebuild(Element el) {
      el.markNeedsBuild();
      el.visitChildren(rebuild);
    }

    (context as Element).visitChildren(rebuild);
    setState(() {});
  }

  Color translateColorSetting() {
    return switch (appdata.settings['color']) {
      'red' => Colors.red,
      'pink' => Colors.pink,
      'purple' => Colors.purple,
      'green' => Colors.green,
      'orange' => Colors.orange,
      'blue' => Colors.blue,
      'yellow' => Colors.yellow,
      'cyan' => Colors.cyan,
      _ => Colors.blue,
    };
  }

  ThemeData getTheme(
    Color primary,
    Color? secondary,
    Color? tertiary,
    Brightness brightness,
  ) {
    String? font;
    List<String>? fallback;
    if (App.isLinux || App.isWindows) {
      font = 'Noto Sans CJK';
      fallback = [
        'Segoe UI',
        'Noto Sans SC',
        'Noto Sans TC',
        'Noto Sans',
        'Microsoft YaHei',
        'PingFang SC',
        'Arial',
        'sans-serif',
      ];
    }
    final themeCfg = loadThemeSystemConfig();
    // P0 Venera Classic: exactly the pre-theme construction (seed
    // from legacy theme color / dynamic color, vividBackground
    // tones, no scaffold override) when nothing else is layered.
    final classicResolved = themeCfg.resolve(null, brightness == Brightness.dark);
    final isPureClassic =
        classicResolved.preset == ThemePreset.standard &&
        themeCfg.fontScale == 1.0 &&
        themeCfg.customFontPath == null &&
        !themeCfg.globalBackground.enabled &&
        !themeCfg.pageBackground.enabled &&
        themeCfg.pageBackgrounds.values.every((e) => !e.enabled) &&
        themeCfg.extraBackgroundPaths.isEmpty &&
        !themeCfg.gradientOverlay;
    if (isPureClassic) {
      return ThemeData(
        colorScheme: SeedColorScheme.fromSeeds(
          primaryKey: primary,
          secondaryKey: secondary,
          tertiaryKey: tertiary,
          brightness: brightness,
          tones: FlexTones.vividBackground(brightness),
        ),
        fontFamily: font,
        fontFamilyFallback: fallback,
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        hoverColor: Colors.transparent,
      );
    }
    if (themeCfg.customFontPath != null) {
      ensureThemeFontLoaded().then((f) {
        if (f != null && mounted) setState(() {});
      });
      font = themeCustomFontFamily;
    }
    // Legacy theme_mode drives light/dark variants of every preset;
    // legacy theme color seeds standard/custom. Standard preset with
    // no holiday override is exactly the original pre-theme style.
    final resolved = themeCfg.resolve(null, brightness == Brightness.dark);
    final usePreset =
        resolved.preset != ThemePreset.standard ||
        themeCfg.preset == ThemePreset.custom;
    final effectiveBrightness = usePreset
        ? (resolved.colors.isDark ? Brightness.dark : Brightness.light)
        : brightness;
    var scheme = SeedColorScheme.fromSeeds(
      primaryKey: usePreset
          ? (themeCfg.preset == ThemePreset.custom &&
                    themeCfg.customColors.primary == null
                ? primary
                : Color(resolved.colors.primary))
          : primary,
      secondaryKey: usePreset ? Color(resolved.colors.secondary) : secondary,
      tertiaryKey: tertiary,
      brightness: effectiveBrightness,
      // Tones must match the effective brightness: using the slot
      // brightness made a light preset in the darkTheme slot produce
      // black containers with dark text (chapter buttons).
      tones: FlexTones.vividBackground(effectiveBrightness),
    );
    if (usePreset) {
      final c = resolved.colors;
      scheme = scheme.copyWith(
        primary: Color(c.primary),
        onPrimary: Color(c.onPrimary),
        primaryContainer: Color(c.surface),
        onPrimaryContainer: Color(c.text),
        secondary: Color(c.secondary),
        onSecondary: Color(themeReadableOn(c.secondary)),
        secondaryContainer: Color(c.surface),
        onSecondaryContainer: Color(c.text),
        tertiaryContainer: Color(c.surface),
        onTertiaryContainer: Color(c.text),
        surface: Color(c.surface),
        onSurface: Color(c.text),
        onSurfaceVariant: Color(c.text),
        surfaceContainerLowest: Color(c.background),
        surfaceContainerLow: Color(c.surface),
        surfaceContainer: Color(c.surface),
        surfaceContainerHigh: Color(c.surface),
        surfaceContainerHighest: Color(c.surface),
      );
    }
    final hasBg =
        themeCfg.globalBackground.enabled ||
        themeCfg.pageBackground.enabled ||
        themeCfg.pageBackgrounds.values.any((e) => e.enabled);
    final base = ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: hasBg
          ? Colors.transparent
          : Color(
              resolved.colors.background,
            ).withValues(alpha: usePreset ? 1 : 0),
      fontFamily: font,
      fontFamilyFallback: fallback,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      hoverColor: Colors.transparent,
    );
    // Safe per-style scaling: TextTheme.apply(fontSizeFactor:) asserts
    // on sizeless styles and bricked startup once a scale != 1 was
    // persisted. Font scale applies under the standard preset too.
    final scaledTextTheme = scaleTextThemeSafely(
      base.textTheme,
      resolved.fontScale,
      bodyColor: usePreset ? Color(resolved.colors.text) : null,
      displayColor: usePreset ? Color(resolved.colors.text) : null,
    );
    if (!usePreset && !hasBg) {
      return base.copyWith(
        scaffoldBackgroundColor: scheme.surface,
        textTheme: scaledTextTheme,
      );
    }
    return base.copyWith(textTheme: scaledTextTheme);
  }

  @override
  Widget build(BuildContext context) {
    Widget home;
    if (appdata.settings['authorizationRequired']) {
      home = AuthPage(
        onSuccessfulAuth: () {
          App.rootContext.toReplacement(() => const MainPage());
        },
      );
    } else {
      home = const MainPage();
    }
    return DynamicColorBuilder(
      builder: (light, dark) {
        Color? primary, secondary, tertiary;
        if (appdata.settings['color'] != 'system' ||
            light == null ||
            dark == null) {
          primary = translateColorSetting();
        } else {
          primary = light.primary;
          secondary = light.secondary;
          tertiary = light.tertiary;
        }
        return MaterialApp(
          title: "venera",
          home: home,
          debugShowCheckedModeBanner: false,
          theme: getTheme(primary, secondary, tertiary, Brightness.light),
          scrollBehavior: const _NoOverscrollScrollBehavior(),
          navigatorKey: App.rootNavigatorKey,
          darkTheme: getTheme(primary, secondary, tertiary, Brightness.dark),
          themeMode: switch (appdata.settings['theme_mode']) {
            'light' => ThemeMode.light,
            'dark' => ThemeMode.dark,
            _ => ThemeMode.system,
          },
          color: Colors.transparent,
          localizationsDelegates: [
            GlobalMaterialLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          locale: () {
            var lang = appdata.settings['language'];
            if (lang == 'system') {
              return null;
            }
            return switch (lang) {
              'zh-CN' => const Locale('zh', 'CN'),
              'zh-TW' => const Locale('zh', 'TW'),
              'en-US' => const Locale('en'),
              _ => null,
            };
          }(),
          supportedLocales: const [
            Locale('zh', 'CN'),
            Locale('zh', 'TW'),
            Locale('en'),
          ],
          builder: (context, widget) {
            ErrorWidget.builder = (details) {
              Log.error(
                "Unhandled Exception",
                "${details.exception}\n${details.stack}",
              );
              return Material(
                child: Center(child: Text(details.exception.toString())),
              );
            };
            if (widget != null) {
              /// 如果无法检测到状态栏高度设定指定高度
              /// https://github.com/flutter/flutter/issues/161086
              final mediaQuery = MediaQuery.of(context);
              final isFullscreenMode = appdata.settings.fullscreenMode;
              var isPaddingCheckError = isFullscreenMode
                  ? mediaQuery.viewPadding.top > 200
                  : (mediaQuery.viewPadding.top <= 0 ||
                        mediaQuery.viewPadding.top > 200);

              if (isPaddingCheckError && Platform.isAndroid) {
                widget = MediaQuery(
                  data: mediaQuery.copyWith(
                    viewPadding: EdgeInsets.only(
                      top: 15,
                      bottom: isFullscreenMode
                          ? mediaQuery.viewPadding.bottom
                          : 15,
                    ),
                    padding: EdgeInsets.only(
                      top: 15,
                      bottom: isFullscreenMode ? mediaQuery.padding.bottom : 15,
                    ),
                  ),
                  child: widget,
                );
              }

              widget = ThemeBackgroundLayer(child: OverlayWidget(widget));
              if (App.isDesktop) {
                widget = Shortcuts(
                  shortcuts: {
                    LogicalKeySet(LogicalKeyboardKey.escape):
                        VoidCallbackIntent(App.pop),
                  },
                  child: MouseBackDetector(
                    onTapDown: App.pop,
                    child: WindowFrame(widget),
                  ),
                );
              }
              return _SystemUiProvider(
                Material(
                  color: App.isLinux ? Colors.transparent : null,
                  child: Stack(
                    children: [widget, const FloatingGestureLayer()],
                  ),
                ),
              );
            }
            throw ('widget is null');
          },
        );
      },
    );
  }
}

class _SystemUiProvider extends StatelessWidget {
  const _SystemUiProvider(this.child);

  final Widget child;

  @override
  Widget build(BuildContext context) {
    var brightness = Theme.of(context).brightness;
    SystemUiOverlayStyle systemUiStyle;
    if (brightness == Brightness.light) {
      systemUiStyle = SystemUiOverlayStyle.dark.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.dark,
      );
    } else {
      systemUiStyle = SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
      );
    }
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: systemUiStyle,
      child: child,
    );
  }
}

class _NoOverscrollScrollBehavior extends MaterialScrollBehavior {
  const _NoOverscrollScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    // Remove glow / overscroll indicator for e-ink mode
    return child;
  }

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    // Use clamping physics to avoid bouncing
    return const ClampingScrollPhysics();
  }
}
