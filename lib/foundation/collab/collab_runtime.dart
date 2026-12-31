import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/image_processing/image_processing_engine.dart';
import 'package:venera/foundation/image_processing/processing_recipe.dart';
import 'package:venera/foundation/log.dart';

import 'collab_client.dart';
import 'collab_server.dart';

/// Bridges [Appdata] settings with [ImageProcessingEngine], [CollabServer],
/// and [CollabClient].
class CollabRuntime {
  const CollabRuntime._();

  static void syncFromAppdata({bool startServerIfEnabled = true}) {
    ImageProcessingEngine.instance.remoteProcessor = CollabClient.instance;

    final host = appdata.settings['collabServerHost']?.toString() ?? '';
    final clientPort =
        (appdata.settings['collabServerClientPort'] as num?)?.toInt() ?? 18765;
    final timeoutMs =
        (appdata.settings['collabTimeoutMs'] as num?)?.toInt() ?? 8000;
    final token = appdata.settings['collabPairingToken']?.toString() ?? '';

    CollabClient.instance.configure(
      host: host,
      port: clientPort,
      pairingToken: token,
      timeoutMs: timeoutMs,
    );

    CollabServer.instance.bindRecipeReader(
      () => ImageProcessingRecipe.fromJson(
        appdata.settings['imageProcessingRecipe'],
      ),
    );

    if (startServerIfEnabled &&
        appdata.settings['collabServerEnabled'] == true) {
      final serverPort =
          (appdata.settings['collabServerPort'] as num?)?.toInt() ?? 18765;
      CollabServer.instance
          .start(
            port: serverPort,
            pairingToken: token,
            initialRecipe: ImageProcessingRecipe.fromJson(
              appdata.settings['imageProcessingRecipe'],
            ),
          )
          .catchError((Object e, StackTrace s) {
            Log.error('CollabServer', 'Auto-start failed: $e', s);
          });
    }
  }
}
