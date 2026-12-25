import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;

/// Test override to exercise web runtime branches in VM unit/widget tests.
@visibleForTesting
bool? debugIsWebOverride;

/// Whether the current execution should behave as the web edition.
bool get isWebRuntime => debugIsWebOverride ?? kIsWeb;
