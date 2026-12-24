import '../domain/cast_models.dart';
import 'cast_link_stub.dart' if (dart.library.io) 'cast_link_plugin.dart';

enum CastLinkState { disconnected, connecting, connected }

/// Finds TVs and carries messages to the receiver page. Hides the Cast plugin
/// so that everything above it can be tested without a device.
abstract class CastLink {
  /// Prepares the Cast SDK. False when this device cannot cast (for example
  /// without Google Play services).
  Future<bool> initialize();

  Stream<List<CastDevice>> get devices;

  /// Emits on every change. [state] holds the latest value.
  Stream<CastLinkState> get stateChanges;
  CastLinkState get state;

  /// Decoded messages from the TV.
  Stream<Map<String, Object?>> get messages;

  Future<void> startDiscovery();
  Future<void> stopDiscovery();

  /// Starts connecting. The outcome arrives through [stateChanges].
  Future<bool> connect(CastDevice device);

  /// Ends the session, and closes the receiver page unless told otherwise.
  Future<void> disconnect({bool closeReceiver = true});

  /// False when the message could not be sent.
  Future<bool> send(Map<String, Object?> message);

  void dispose();
}

CastLink createCastLink() => createPlatformCastLink();
