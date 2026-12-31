import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/collab/collab_client.dart';
import 'package:venera/foundation/collab/collab_server.dart';
import 'package:venera/foundation/image_processing/halftone_matrices.dart';
import 'package:venera/foundation/image_processing/image_processing_engine.dart';
import 'package:venera/foundation/image_processing/logical_page.dart';
import 'package:venera/foundation/image_processing/pixel_kernel.dart';
import 'package:venera/foundation/image_processing/processed_image_cache.dart';
import 'package:venera/foundation/image_processing/processing_recipe.dart';
import 'package:venera/pages/image_processing/collab_settings_dialog.dart';
import 'package:venera/pages/image_processing/image_processing_preview_page.dart';
import 'package:venera/pages/settings/settings_page.dart';

void main() {
  testWidgets('ImageProcessingPreviewPage renders locally, switches presets, and saves recipe', (tester) async {
    ImageProcessingRecipe? saved;
    final engine = ImageProcessingEngine(cache: ProcessedImageCache());

    await tester.pumpWidget(
      MaterialApp(
        home: ImageProcessingPreviewPage(
          initialRecipe: ImageProcessingRecipe.passthrough,
          engine: engine,
          onSaveRecipe: (recipe) {
            saved = recipe;
          },
        ),
      ),
    );

    // Let built-in sample & real Isolate/ui.Image decoding finish.
    await tester.runAsync(() async {
      await Future.delayed(const Duration(milliseconds: 250));
    });
    await tester.pump();
    await tester.runAsync(() async {
      await Future.delayed(const Duration(milliseconds: 250));
    });
    await tester.pump();

    expect(find.text('Image Processing Preview'), findsOneWidget);
    expect(find.text('E-Ink Crisp B&W'), findsOneWidget);

    // Tap preset chip
    await tester.tap(find.text('E-Ink Crisp B&W'));
    await tester.pump();
    await tester.runAsync(() async {
      await Future.delayed(const Duration(milliseconds: 250));
    });
    await tester.pump();

    // Switch compare view mode
    await tester.tap(find.text('Side-by-Side'));
    await tester.pump();
    expect(find.text('Original'), findsWidgets);
    expect(find.text('Processed'), findsWidgets);

    // Save recipe
    await tester.tap(find.byKey(const ValueKey('preview_apply_save_button')));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    expect(saved!.enabled, isTrue);
    expect(saved!.ditherAlgorithm, DitherAlgorithm.floydSteinberg);
  });

  testWidgets('ImageProcessingPreviewPage exposes grouped dither menu, blue noise warning, tier confirmation, clamped notice & timing', (tester) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    ImageProcessingRecipe? saved;
    final engine = ImageProcessingEngine(
      cache: ProcessedImageCache(),
      localCapabilityTier: AlgorithmCostTier.balanced,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ImageProcessingPreviewPage(
          initialRecipe: const ImageProcessingRecipe(
            enabled: true,
            ditherAlgorithm: DitherAlgorithm.jarvis,
            qualityTier: AlgorithmCostTier.fine,
            allowExceedCapability: false,
          ),
          initialCapabilityTier: AlgorithmCostTier.balanced,
          onCapabilityTierChanged: (_) {},
          engine: engine,
          onSaveRecipe: (r) => saved = r,
        ),
      ),
    );

    // Initially before engine finishes processing sample, Last Processing Time shows No data yet.
    final controlsList = find.byType(ListView).first;
    final controlsScrollable = find.descendant(
      of: controlsList,
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('preview_last_timing_tile')),
      200,
      scrollable: controlsScrollable,
    );
    expect(find.text('No data yet'), findsOneWidget);

    for (var i = 0;
        i < 20 && find.textContaining(' ms').evaluate().isEmpty;
        i++) {
      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();
    }

    // Clamped notice appears because Jarvis (Fine) exceeds effective Balanced tier.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('preview_tier_clamped_notice')),
      200,
      scrollable: controlsScrollable,
    );
    expect(find.byKey(const ValueKey('preview_tier_clamped_notice')), findsOneWidget);
    expect(
      find.text('Actually Using: Floyd-Steinberg (Limited by Tier)'),
      findsOneWidget,
    );
    expect(engine.lastProcessingElapsedMs, isNotNull);
    expect(find.textContaining(' ms'), findsOneWidget);

    Future<void> flushPreview() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 150));
      });
      await tester.pump();
    }

    // Open grouped dither dropdown and select Blue Noise 64x64 under Experimental.
    await tester.tap(find.byKey(const ValueKey('preview_dither_dropdown')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Tier: Light'), findsWidgets);
    expect(find.text('Tier: Balanced'), findsWidgets);
    expect(find.text('Tier: Fine'), findsWidgets);
    expect(find.text('Experimental'), findsWidgets);

    final bnFinder = find.text('Blue Noise 64×64').last;
    await tester.ensureVisible(bnFinder);
    await tester.tap(bnFinder);
    await flushPreview();

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('preview_blue_noise_warning')),
      200,
      scrollable: controlsScrollable,
    );
    expect(find.byKey(const ValueKey('preview_blue_noise_warning')), findsOneWidget);
    expect(
      find.textContaining('Experimental: Blue noise combined with other settings'),
      findsOneWidget,
    );
    expect(
      find.textContaining('may not produce expected results'),
      findsOneWidget,
    );
    expect(find.textContaining('B&W threshold enabled'), findsNothing);

    // Switch algorithm back to Jarvis and exceed capability via Quality Tier dropdown confirmation.
    await tester.tap(find.byKey(const ValueKey('preview_dither_dropdown')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final jarvisFinder = find.text('Jarvis').last;
    await tester.ensureVisible(jarvisFinder);
    await tester.tap(jarvisFinder);
    await flushPreview();

    // First set Quality Tier to Light so selecting Fine triggers a real change & dialog.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('preview_quality_tier_dropdown')),
      -200,
      scrollable: controlsScrollable,
    );
    await tester.tap(find.byKey(const ValueKey('preview_quality_tier_dropdown')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Light Tier').last);
    await flushPreview();

    await tester.tap(find.byKey(const ValueKey('preview_quality_tier_dropdown')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Fine Tier').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Exceed Capability Tier?'), findsOneWidget);

    // Confirm exceeding capability -> sets allowExceedCapability=true, hides clamped notice.
    await tester.tap(find.text('Confirm'));
    await flushPreview();
    expect(find.byKey(const ValueKey('preview_tier_clamped_notice')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('preview_apply_save_button')));
    await tester.pumpAndSettle();
    expect(saved, isNotNull);
    expect(saved!.qualityTier, AlgorithmCostTier.fine);
    expect(saved!.allowExceedCapability, isTrue);
    expect(saved!.ditherAlgorithm, DitherAlgorithm.jarvis);
  });

  testWidgets('CollabSettingsDialog starts server, switches mode, and syncs profile', (tester) async {
    final prevOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() async {
      HttpOverrides.global = prevOverrides;
      await CollabServer.instance.stop();
      appdata.settings['collabServerEnabled'] = false;
      appdata.settings['collabServerHost'] = '';
      appdata.settings['processingExecutionMode'] =
          ProcessingExecutionMode.localOnly.wireName;
    });

    appdata.settings['imageProcessingRecipe'] =
        ImageProcessingRecipe.presetEinkGray16.toJson();

    await tester.runAsync(() async {
      await CollabServer.instance.start(
        port: 0,
        bindAddress: InternetAddress.loopbackIPv4,
        initialRecipe: ImageProcessingRecipe.presetEinkGray16,
      );
    });
    final boundPort = CollabServer.instance.port;
    expect(boundPort, greaterThan(0));

    appdata.settings['collabServerHost'] = InternetAddress.loopbackIPv4.address;
    appdata.settings['collabServerClientPort'] = boundPort;

    String? changedKey;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CollabSettingsDialog(
            onConfigChanged: (k) => changedKey = k,
          ),
        ),
      ),
    );
    await tester.pump();

    // Switch mode to LAN Server
    await tester.tap(find.text('LAN Server'));
    await tester.pump();
    expect(changedKey, 'processingExecutionMode');
    expect(
      appdata.settings['processingExecutionMode'],
      ProcessingExecutionMode.remoteAssisted.wireName,
    );

    // Tap Test Connection
    await tester.tap(find.text('Test Connection'));
    await tester.pump();
    for (int i = 0;
        i < 20 &&
            CollabClient.instance.status.state ==
                CollabConnectionState.connecting;
        i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(
      CollabClient.instance.status.state,
      CollabConnectionState.connected,
    );

    // Tap Sync Profile
    await tester.tap(find.text('Sync Profile'));
    await tester.pump();
    for (int i = 0;
        i < 20 && find.textContaining('Synced profile').evaluate().isEmpty;
        i++) {
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(changedKey, 'imageProcessingRecipe');
    expect(find.textContaining('Synced profile'), findsOneWidget);
  });

  testWidgets('ReaderSettings renders capability tier, quality tier confirmation, last timing & clamped notice', (tester) async {
    final prevRecipe = appdata.settings['imageProcessingRecipe'];
    final prevCap = appdata.settings['processingCapabilityTier'];
    ImageProcessingEngine.instance.clearLastProcessingElapsedMsForTesting();
    addTearDown(() {
      appdata.settings.setRawForTesting('imageProcessingRecipe', prevRecipe);
      appdata.settings.setRawForTesting('processingCapabilityTier', prevCap);
      ImageProcessingEngine.instance.clearLastProcessingElapsedMsForTesting();
    });

    appdata.settings.setProcessingCapabilityTier(AlgorithmCostTier.balanced);
    appdata.settings.setRawForTesting(
      'imageProcessingRecipe',
      const ImageProcessingRecipe(
        enabled: true,
        ditherAlgorithm: DitherAlgorithm.jarvis,
        qualityTier: AlgorithmCostTier.fine,
        allowExceedCapability: false,
      ).toJson(),
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ReaderSettings(),
        ),
      ),
    );
    await tester.pump();

    final scrollable = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('Device Capability Tier'),
      300,
      scrollable: scrollable,
    );
    await tester.scrollUntilVisible(
      find.text('Last Processing Time'),
      300,
      scrollable: scrollable,
    );
    expect(find.text('Device Capability Tier'), findsOneWidget);
    expect(find.text('Processing Quality Tier'), findsOneWidget);
    expect(find.text('Last Processing Time'), findsOneWidget);
    expect(find.text('No data yet'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Actually Using: Floyd-Steinberg (Limited by Tier)'),
      200,
      scrollable: scrollable,
    );
    expect(
      find.text('Actually Using: Floyd-Steinberg (Limited by Tier)'),
      findsOneWidget,
    );

    // Open Processing Quality Tier menu and confirm Fine Tier on Balanced capability.
    await tester.scrollUntilVisible(
      find.text('Processing Quality Tier'),
      -200,
      scrollable: scrollable,
    );
    await tester.ensureVisible(find.text('Processing Quality Tier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Processing Quality Tier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Light Tier').last);
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Processing Quality Tier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Processing Quality Tier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Fine Tier').last);
    await tester.pumpAndSettle();
    expect(find.text('Exceed Capability Tier?'), findsOneWidget);

    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(
      find.text('Actually Using: Floyd-Steinberg (Limited by Tier)'),
      findsNothing,
    );

    // Lowering Quality Tier back to <= Balanced must reset allowExceedCapability=false,
    // so subsequently lowering Device Capability Tier to Light clamps cleanly.
    await tester.tap(find.text('Processing Quality Tier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Balanced Tier').last);
    await tester.pumpAndSettle();

    final afterLower = ImageProcessingRecipe.fromJson(
      appdata.settings['imageProcessingRecipe'],
    );
    expect(afterLower.allowExceedCapability, isFalse);

    await tester.ensureVisible(find.text('Device Capability Tier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Device Capability Tier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Light Tier').last);
    await tester.pumpAndSettle();
    expect(
      find.text('Actually Using: Bayer 8×8 (Limited by Tier)'),
      findsOneWidget,
    );
  });

  group('Stage 2A Preview UI, colored built-in sample & kernel wiring', () {
    Future<void> waitForPreviewIdle(WidgetTester tester) async {
      await tester.pump();
      for (var i = 0; i < 40; i++) {
        final hasSpinner =
            find.byType(CircularProgressIndicator).evaluate().isNotEmpty;
        final hasRaw = find.byType(RawImage).evaluate().isNotEmpty;
        if (!hasSpinner && hasRaw) {
          break;
        }
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
      // Drain any trailing queued render frame.
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 60)));
      await tester.pump();
    }

    Future<String> captureProcessedPixelsHash(WidgetTester tester) async {
      if (find.text('Hold for Original').evaluate().isEmpty &&
          find.text('Result').evaluate().isNotEmpty) {
        await tester.tap(find.text('Result'));
        await tester.pump();
      }
      await waitForPreviewIdle(tester);
      final rawWidget = tester.widget<RawImage>(find.byType(RawImage).last);
      final img = rawWidget.image!;
      final bd = await tester.runAsync(
        () => img.toByteData(format: ui.ImageByteFormat.rawRgba),
      );
      return sha256.convert(Uint8List.view(bd!.buffer)).toString();
    }

    test('built-in sample keeps 480x640 size, retains legacy zones, and adds saturated color patches & hue gradient', () {
      final sample = buildBuiltInPreviewSampleRgba();
      expect(sample.width, 480);
      expect(sample.height, 640);

      List<int> px(int x, int y) {
        final p = (y * sample.width + x) * 4;
        return [
          sample.rgba[p],
          sample.rgba[p + 1],
          sample.rgba[p + 2],
          sample.rgba[p + 3],
        ];
      }

      // Outer aged paper + top grayscale bar + panel border preserved.
      expect(px(10, 10), [242, 238, 228, 255]);
      expect(px(32, 80)[0], lessThan(10));
      expect(px(440, 80)[0], greaterThan(245));
      expect(px(38, 200), [18, 18, 20, 255]);

      // High-saturation color swatches inside [48..432) x [186..224).
      final red = px(70, 200);
      final green = px(130, 200);
      final blue = px(180, 200);
      final yellow = px(345, 200);
      expect(red[0] - red[1], greaterThan(150));
      expect(green[1] - green[0], greaterThan(150));
      expect(blue[2] - blue[0], greaterThan(150));
      expect(yellow[0], greaterThan(220));
      expect(yellow[1], greaterThan(200));
      expect(yellow[2], lessThan(50));

      // Rainbow gradient row has diverse non-gray hues across x.
      final gradA = px(80, 248);
      final gradB = px(240, 248);
      expect(gradA[0] != gradA[1] || gradA[1] != gradA[2], isTrue);
      expect(gradA, isNot(equals(gradB)));

      // Different grayscale modes produce 4 distinct outputs on the built-in sample.
      final hashes = <String>{
        for (final mode in GrayscaleMode.values)
          sha256
              .convert(
                processRgbaSync(
                  PixelKernelRequest(
                    rgba: sample.rgba,
                    width: sample.width,
                    height: sample.height,
                    recipe: ImageProcessingRecipe(
                      enabled: true,
                      grayscale: true,
                      grayscaleMode: mode,
                    ),
                  ),
                ).rgba,
              )
              .toString(),
      };
      expect(hashes.length, 4);
    });

    testWidgets('GrayscaleMode dropdown toggles visibility, changes rendered pixels, and retains config when grayscale disabled', (tester) async {
      tester.view.physicalSize = const Size(1400, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      ImageProcessingRecipe? saved;
      final engine = ImageProcessingEngine(cache: ProcessedImageCache());
      await tester.pumpWidget(
        MaterialApp(
          home: ImageProcessingPreviewPage(
            initialRecipe: const ImageProcessingRecipe(
              enabled: true,
              grayscale: true,
              grayscaleMode: GrayscaleMode.bt601,
              ditherAlgorithm: DitherAlgorithm.none,
            ),
            engine: engine,
            onSaveRecipe: (r) => saved = r,
          ),
        ),
      );

      final hashBt601 = await captureProcessedPixelsHash(tester);
      expect(find.byKey(const ValueKey('preview_grayscale_mode_dropdown')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('preview_grayscale_mode_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Max Channel').last);
      final hashMax = await captureProcessedPixelsHash(tester);
      expect(hashMax, isNot(equals(hashBt601)));

      await tester.tap(find.byKey(const ValueKey('preview_grayscale_mode_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Min Channel').last);
      final hashMin = await captureProcessedPixelsHash(tester);
      expect(hashMin, isNot(equals(hashBt601)));
      expect(hashMin, isNot(equals(hashMax)));

      // Disabling Grayscale hides dropdown while preserving Min Channel on save.
      await tester.tap(find.byKey(const ValueKey('preview_grayscale_switch')));
      await waitForPreviewIdle(tester);
      expect(find.byKey(const ValueKey('preview_grayscale_mode_dropdown')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('preview_apply_save_button')));
      await tester.pumpAndSettle();
      expect(saved, isNotNull);
      expect(saved!.grayscale, isFalse);
      expect(saved!.grayscaleMode, GrayscaleMode.minChannel);
    });

    testWidgets('dither != none disables threshold controls, resets enableThreshold, and preserves threshold slider value', (tester) async {
      tester.view.physicalSize = const Size(1400, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final engine = ImageProcessingEngine(cache: ProcessedImageCache());
      await tester.pumpWidget(
        MaterialApp(
          home: ImageProcessingPreviewPage(
            initialRecipe: const ImageProcessingRecipe(
              enabled: true,
              ditherAlgorithm: DitherAlgorithm.none,
              enableThreshold: true,
              threshold: 204,
            ),
            engine: engine,
          ),
        ),
      );
      await waitForPreviewIdle(tester);

      final controlsScrollable = find.descendant(
        of: find.byType(ListView).first,
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('preview_threshold_slider')),
        200,
        scrollable: controlsScrollable,
      );
      var threshSwitch = tester.widget<SwitchListTile>(
        find.byKey(const ValueKey('preview_threshold_switch')),
      );
      var threshSlider = tester.widget<Slider>(
        find.byKey(const ValueKey('preview_threshold_slider')),
      );
      expect(threshSwitch.onChanged, isNotNull);
      expect(threshSwitch.value, isTrue);
      expect(threshSlider.onChanged, isNotNull);
      expect(threshSlider.value, 204);

      // Switch to Floyd-Steinberg -> threshold controls become greyed/disabled and notice appears.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('preview_dither_dropdown')),
        -200,
        scrollable: controlsScrollable,
      );
      await tester.tap(find.byKey(const ValueKey('preview_dither_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Floyd-Steinberg').last);
      await waitForPreviewIdle(tester);

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('preview_threshold_slider')),
        200,
        scrollable: controlsScrollable,
      );
      expect(
        find.byKey(const ValueKey('preview_threshold_disabled_notice')),
        findsOneWidget,
      );
      threshSwitch = tester.widget<SwitchListTile>(
        find.byKey(const ValueKey('preview_threshold_switch')),
      );
      threshSlider = tester.widget<Slider>(
        find.byKey(const ValueKey('preview_threshold_slider')),
      );
      expect(threshSwitch.value, isFalse);
      expect(threshSwitch.onChanged, isNull);
      expect(threshSlider.onChanged, isNull);
      expect(threshSlider.value, 204);

      // Switch back to None -> switch is active again (remains off so no ghost threshold),
      // turning it back ON keeps original threshold 204.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('preview_dither_dropdown')),
        -200,
        scrollable: controlsScrollable,
      );
      await tester.tap(find.byKey(const ValueKey('preview_dither_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('None').last);
      await waitForPreviewIdle(tester);

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('preview_threshold_switch')),
        200,
        scrollable: controlsScrollable,
      );
      threshSwitch = tester.widget<SwitchListTile>(
        find.byKey(const ValueKey('preview_threshold_switch')),
      );
      expect(threshSwitch.onChanged, isNotNull);
      expect(threshSwitch.value, isFalse);

      await tester.tap(find.byKey(const ValueKey('preview_threshold_switch')));
      await waitForPreviewIdle(tester);
      threshSlider = tester.widget<Slider>(
        find.byKey(const ValueKey('preview_threshold_slider')),
      );
      expect(threshSlider.onChanged, isNotNull);
      expect(threshSlider.value, 204);
    });

    testWidgets('errorStrength, amPeriod, and amAngle controls toggle conditionally, change rendered pixels, and keep values across switches', (tester) async {
      tester.view.physicalSize = const Size(1400, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      ImageProcessingRecipe? saved;
      final engine = ImageProcessingEngine(
        cache: ProcessedImageCache(),
        localCapabilityTier: AlgorithmCostTier.fine,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: ImageProcessingPreviewPage(
            initialCapabilityTier: AlgorithmCostTier.fine,
            initialRecipe: const ImageProcessingRecipe(
              enabled: true,
              ditherAlgorithm: DitherAlgorithm.floydSteinberg,
              errorStrength: 1.0,
              amPeriod: 8,
              amAngle: AmScreenAngle.deg0,
              qualityTier: AlgorithmCostTier.fine,
            ),
            onCapabilityTierChanged: (_) {},
            engine: engine,
            onSaveRecipe: (r) => saved = r,
          ),
        ),
      );

      final hashFs10 = await captureProcessedPixelsHash(tester);
      final controlsScrollable = find.descendant(
        of: find.byType(ListView).first,
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('preview_error_strength_slider')),
        200,
        scrollable: controlsScrollable,
      );
      final strengthSlider = tester.widget<Slider>(
        find.byKey(const ValueKey('preview_error_strength_slider')),
      );
      expect(strengthSlider.min, 0.0);
      expect(strengthSlider.max, 1.0);
      expect(strengthSlider.divisions, 20);
      expect(find.byKey(const ValueKey('preview_am_period_selector')), findsNothing);
      expect(find.byKey(const ValueKey('preview_am_angle_selector')), findsNothing);

      // Update errorStrength to 0.25 -> rendered pixels change.
      strengthSlider.onChanged!(0.25);
      final hashFs025 = await captureProcessedPixelsHash(tester);
      expect(hashFs025, isNot(equals(hashFs10)));

      // Switch to AM Screen -> errorStrength hides; period & angle show cleanly.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('preview_dither_dropdown')),
        -200,
        scrollable: controlsScrollable,
      );
      await tester.tap(find.byKey(const ValueKey('preview_dither_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('AM Screen').last);
      final hashAmP8A0 = await captureProcessedPixelsHash(tester);

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('preview_am_angle_selector')),
        200,
        scrollable: controlsScrollable,
      );
      expect(find.byKey(const ValueKey('preview_error_strength_slider')), findsNothing);
      expect(find.byKey(const ValueKey('preview_am_period_selector')), findsOneWidget);
      expect(find.byKey(const ValueKey('preview_am_angle_selector')), findsOneWidget);

      final periodSeg = tester.widget<SegmentedButton<int>>(
        find.byKey(const ValueKey('preview_am_period_selector')),
      );
      expect(
        periodSeg.segments.map((s) => s.value).toList(),
        kSupportedAmPeriods,
      );
      final angleSeg = tester.widget<SegmentedButton<AmScreenAngle>>(
        find.byKey(const ValueKey('preview_am_angle_selector')),
      );
      expect(
        angleSeg.segments.map((s) => s.value).toList(),
        const [AmScreenAngle.deg0, AmScreenAngle.deg45],
      );

      // Change AM period to 12 -> rendered pixels change.
      await tester.tap(find.text('12'));
      final hashAmP12A0 = await captureProcessedPixelsHash(tester);
      expect(hashAmP12A0, isNot(equals(hashAmP8A0)));

      // Change AM angle to 45° -> rendered pixels change.
      await tester.tap(find.text('45°'));
      final hashAmP12A45 = await captureProcessedPixelsHash(tester);
      expect(hashAmP12A45, isNot(equals(hashAmP12A0)));

      // Switch back to Floyd-Steinberg and verify errorStrength=0.25 + AM values stayed intact.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('preview_dither_dropdown')),
        -200,
        scrollable: controlsScrollable,
      );
      await tester.tap(find.byKey(const ValueKey('preview_dither_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Floyd-Steinberg').last);
      await waitForPreviewIdle(tester);

      await tester.tap(find.byKey(const ValueKey('preview_apply_save_button')));
      await tester.pumpAndSettle();
      expect(saved, isNotNull);
      expect(saved!.errorStrength, closeTo(0.25, 1e-6));
      expect(saved!.amPeriod, 12);
      expect(saved!.amAngle, AmScreenAngle.deg45);
    });

    testWidgets('status Chip shows resolved pixelRecipeHash instead of raw cacheKey when tier-clamped', (tester) async {
      tester.view.physicalSize = const Size(1400, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      const recipe = ImageProcessingRecipe(
        enabled: true,
        ditherAlgorithm: DitherAlgorithm.jarvis,
        qualityTier: AlgorithmCostTier.fine,
        allowExceedCapability: false,
      );
      final resolved = resolveEffectiveRecipe(
        recipe,
        AlgorithmCostTier.balanced,
        recipe.qualityTier,
        recipe.allowExceedCapability,
        isLocalExecution: true,
      );
      expect(resolved.isTierClamped, isTrue);
      expect(
        resolved.pixelRecipeHash.substring(0, 6),
        isNot(equals(recipe.cacheKey.substring(0, 6))),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ImageProcessingPreviewPage(
            initialRecipe: recipe,
            initialCapabilityTier: AlgorithmCostTier.balanced,
            onCapabilityTierChanged: (_) {},
            engine: ImageProcessingEngine(
              cache: ProcessedImageCache(),
              localCapabilityTier: AlgorithmCostTier.balanced,
            ),
          ),
        ),
      );
      await waitForPreviewIdle(tester);

      final chipText = tester
          .widget<Chip>(find.byKey(const ValueKey('preview_status_chip')))
          .label as Text;
      expect(chipText.data, contains('#${resolved.pixelRecipeHash.substring(0, 6)}'));
      expect(chipText.data, isNot(contains('#${recipe.cacheKey.substring(0, 6)}')));
    });
  });
}
