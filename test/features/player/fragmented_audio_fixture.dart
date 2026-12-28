import 'dart:convert';
import 'dart:typed_data';

/// The first boxes of a synthetic fragmented MP4 file.
class FragmentedFile {
  const FragmentedFile(this.head, this.initLength, this.totalLength);

  /// `ftyp`, `moov` and `sidx`; the media itself is not included.
  final Uint8List head;
  final int initLength;
  final int totalLength;
}

List<int> _u32(int value) =>
    (ByteData(4)..setUint32(0, value)).buffer.asUint8List();
List<int> _u16(int value) =>
    (ByteData(2)..setUint16(0, value)).buffer.asUint8List();

List<int> _box(String type, List<int> body) => [
  ..._u32(8 + body.length),
  ...ascii.encode(type),
  ...body,
];

/// [segments] are (bytes, duration in timescale units).
FragmentedFile fragmentedFile({
  int version = 0,
  int timescale = 1000,
  int firstOffset = 0,
  List<(int, int)> segments = const [(1000, 10000), (2000, 10000), (500, 2500)],
  bool hierarchical = false,
  bool withMoov = true,
  int moovPadding = 100,
  String firstBox = 'ftyp',
}) {
  final init = [
    ..._box(firstBox, ascii.encode('dash0000')),
    if (withMoov) ..._box('moov', List.filled(moovPadding, 0)),
  ];
  final sidx = _box('sidx', [
    version, 0, 0, 0, //
    ..._u32(1),
    ..._u32(timescale),
    if (version > 0) ..._u32(0),
    ..._u32(0),
    if (version > 0) ..._u32(0),
    ..._u32(firstOffset),
    ..._u16(0),
    ..._u16(segments.length),
    for (final (bytes, duration) in segments) ...[
      ..._u32(bytes | (hierarchical ? 0x80000000 : 0)),
      ..._u32(duration),
      ..._u32(0x90000000),
    ],
  ]);
  final head = Uint8List.fromList([...init, ...sidx]);
  final media = segments.fold(0, (sum, s) => sum + s.$1);
  return FragmentedFile(head, init.length, head.length + firstOffset + media);
}
