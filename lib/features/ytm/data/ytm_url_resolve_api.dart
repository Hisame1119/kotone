import 'package:dio/dio.dart';

import '../domain/ytm_web_link.dart';

/// Browse endpoint returned by InnerTube `navigation/resolve_url`.
class YtmResolvedBrowseTarget {
  const YtmResolvedBrowseTarget({required this.browseId, this.browseParams});

  final String browseId;
  final String? browseParams;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is YtmResolvedBrowseTarget &&
          browseId == other.browseId &&
          browseParams == other.browseParams;

  @override
  int get hashCode => Object.hash(browseId, browseParams);
}

/// Resolves YouTube / YouTube Music URLs (handles, album `OLAK5uy_` lists) to
/// their InnerTube browse targets.
abstract interface class YtmUrlResolveApi {
  Future<YtmResolvedBrowseTarget?> resolveUrl(
    Uri url, {
    CancelToken? cancelToken,
  });
}

/// Extracts and validates the navigable `browseEndpoint` from a
/// `navigation/resolve_url` response JSON.
///
/// Rejects non-content targets such as `FEmusic_home` (which InnerTube returns
/// with HTTP 200 for unknown handles).
YtmResolvedBrowseTarget? parseResolvedBrowseTarget(Map<String, dynamic> json) {
  final endpoint = json['endpoint'];
  if (endpoint is! Map) return null;
  final browseEndpoint = endpoint['browseEndpoint'];
  if (browseEndpoint is! Map) return null;
  final rawBrowseId = browseEndpoint['browseId'];
  if (rawBrowseId is! String) return null;
  final browseId = rawBrowseId.trim();
  if (!isValidYtmId(browseId)) return null;

  final isNavigable =
      (browseId.startsWith('UC') && browseId.length > 2) ||
      (browseId.startsWith('MPLAUC') && browseId.length > 6) ||
      (browseId.startsWith('MPRE') && browseId.length > 4) ||
      (browseId.startsWith('MPSP') && browseId.length > 4) ||
      (browseId.startsWith('VL') && browseId.length > 2);
  if (!isNavigable) return null;

  final rawParams = browseEndpoint['params'];
  final browseParams = rawParams is String && rawParams.trim().isNotEmpty
      ? rawParams.trim()
      : null;

  return YtmResolvedBrowseTarget(
    browseId: browseId,
    browseParams: browseParams,
  );
}
