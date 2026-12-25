import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 表示文言ではない日本語リテラルの除外リスト。
///
/// 追加する場合は、表示経路が無いこと（パース用・検索クエリ・固有名詞・
/// 自言語表記・開発用画面など）を確認して理由を添えること。
const Map<String, String> _excludedFiles = {
  // かな→ローマ字変換表そのもの。
  'lib/features/translation/data/kana_romaji_converter.dart': '変換表',
  // 開発用プレイグラウンド画面（本番導線なし）。
  'lib/features/lyrics/presentation/screens/lyrics_playground_screen.dart':
      '開発用画面',
  // YTM 応答のパース用ラベル（サーバー文言との照合）。
  'lib/features/ytm/data/ytm_innertube_parser.dart': 'パース用ラベル',
  'lib/features/ytm/data/ytm_podcast_parser.dart': 'パース用ラベル',
  'lib/features/ytm/domain/ytm_metadata_utils.dart': 'パース・サニタイズ用ラベル',
  // サンプル歌詞データ。
  'lib/features/lyrics/data/sample/sample_lyrics_data.dart': 'サンプル歌詞',
};

/// ファイル単位ではなくリテラル単位の除外（検索クエリ・判定用など）。
const Map<String, Set<String>> _excludedLiterals = {
  // ステーションを見つける検索クエリ（表示言語で変えない固定値）。
  'lib/features/station/presentation/providers/station_catalog_providers.dart':
      {'ステーション'},
  // ホームのムード: 検索クエリと既存ディスクキャッシュキーは表示言語で
  // 変えない固定値。「もう一度聴く」はサーバー棚タイトルの判定用。
  'lib/features/ytm/presentation/screens/home_screen.dart': {
    'すべて',
    'リラックス',
    'リラックス 音楽',
    'ワークアウト',
    'ワークアウト 音楽',
    '集中',
    '集中 音楽',
    'エナジー',
    'エナジー 音楽',
    '通勤・通学',
    '通勤・通学 音楽',
    '睡眠',
    '睡眠 音楽',
    'もう一度聴く',
  },
  // 検索カテゴリの固定検索クエリ（表示名は ARB）。
  'lib/features/ytm/presentation/screens/search_screen.dart': {
    'アニメ ソング',
    '最新 ヒットチャート',
    'チル リラックス 音楽',
    '洋楽 ポップス',
    'ボカロ ボーカロイド',
  },
  // アーティスト画面の単曲再生棚の判定用（サーバー棚タイトル。hl: ja 固定）。
  'lib/features/ytm/domain/ytm_models.dart': {'動画', 'トップソング', '人気曲'},
  // サーバー側タイトル・副題の判定用。
  'lib/features/ytm/presentation/screens/ytm_collection_screen.dart': {
    'リキャップ',
    '自動プレイリスト',
  },
  // 候補判定用の除外語と、サーバー棚タイトル「一緒に聴く」の判定用
  // （ホーム続き取得の停止条件、表示文言ではない）。
  'lib/features/ytm/data/ytm_innertube_client.dart': {
    '一緒に聴く',
    'アカペラ',
    'インスト',
    'オフボーカル',
    'カバー',
    'カラオケ',
    'ライブ',
    'リミックス',
    '叩いてみた',
    '弾いてみた',
    '歌ってみた',
    '踊ってみた',
  },
  // 表示言語の自言語表記（表示中ロケールで訳し替えない固定ラベル）。
  'lib/features/settings/presentation/providers/app_locale_provider.dart': {
    '日本語',
    '简体中文',
    '繁體中文',
  },
  // 対訳言語の自言語表記（表示言語とは分離する）。
  'lib/features/translation/domain/translation_models.dart': {'日本語', '中文'},
  // 歌詞パース・判定用の正規表現とラベル。
  'lib/features/lyrics/data/parsers/lrc_parser.dart': {
    r'(synced\s*by|lrc\s*by|lyrics?\s*by|作[詞词]|作曲|[編编]曲|provided\s*by|timing\s*by)',
  },
  'lib/features/lyrics/data/providers/netease_lyrics_provider.dart': {
    '作曲 :',
    '作词 :',
    '版权',
    '纯音乐，请欣赏',
  },
  'lib/features/lyrics/data/providers/track_match.dart': {
    r'[぀-ヿㇰ-ㇿ㐀-䶿一-鿿가-힯ｦ-ﾟ]',
  },
};

final RegExp _japanese = RegExp(r'[\u3040-\u30ff\u3400-\u9fff\uff66-\uff9d]');

/// Dart ソースから文字列リテラル（コメント除外・補間内の入れ子文字列対応）を
/// 行番号付きで取り出す。
List<({int line, String value})> _stringLiterals(String source) {
  final results = <({int line, String value})>[];
  var i = 0;
  var line = 1;
  final n = source.length;

  void advance(int count) {
    for (var k = 0; k < count && i < n; k++) {
      if (source[i] == '\n') line++;
      i++;
    }
  }

  // コード領域を走査する。補間 `${...}` の中もコードとして扱うため、
  // 文字列リテラルを見つけたら中身を読み、補間部分は再帰的に走査する。
  void scanCode({bool inInterpolation = false}) {
    var braceDepth = 0;
    while (i < n) {
      final c = source[i];
      if (inInterpolation) {
        if (c == '{') braceDepth++;
        if (c == '}') {
          if (braceDepth == 0) {
            advance(1);
            return;
          }
          braceDepth--;
        }
      }
      if (source.startsWith('//', i)) {
        while (i < n && source[i] != '\n') {
          i++;
        }
        continue;
      }
      if (source.startsWith('/*', i)) {
        var depth = 1;
        advance(2);
        while (i < n && depth > 0) {
          if (source.startsWith('/*', i)) {
            depth++;
            advance(2);
          } else if (source.startsWith('*/', i)) {
            depth--;
            advance(2);
          } else {
            advance(1);
          }
        }
        continue;
      }
      final isRaw =
          c == 'r' &&
          i + 1 < n &&
          (source[i + 1] == "'" || source[i + 1] == '"');
      final quoteIndex = isRaw ? i + 1 : i;
      if (quoteIndex < n &&
          (source[quoteIndex] == "'" || source[quoteIndex] == '"')) {
        final quote = source[quoteIndex];
        final triple = source.startsWith(quote * 3, quoteIndex);
        final delimiter = triple ? quote * 3 : quote;
        final startLine = line;
        advance((isRaw ? 1 : 0) + delimiter.length);
        final buffer = StringBuffer();
        while (i < n) {
          if (!isRaw && source[i] == r'\') {
            buffer.write(source.substring(i, i + 2 > n ? n : i + 2));
            advance(2);
            continue;
          }
          if (!isRaw && source.startsWith(r'${', i)) {
            advance(2);
            scanCode(inInterpolation: true);
            continue;
          }
          if (source.startsWith(delimiter, i)) {
            advance(delimiter.length);
            break;
          }
          buffer.write(source[i]);
          advance(1);
        }
        results.add((line: startLine, value: buffer.toString()));
        continue;
      }
      advance(1);
    }
  }

  scanCode();
  return results;
}

void main() {
  test('lib 配下に除外リスト外の日本語ハードコード文字列が無い', () {
    final violations = <String>[];
    final files =
        Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))
            .where(
              (f) => !f.path.replaceAll(r'\', '/').contains('l10n/generated'),
            )
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));

    for (final file in files) {
      final path = file.path.replaceAll(r'\', '/');
      if (_excludedFiles.containsKey(path)) continue;
      final allowed = _excludedLiterals[path] ?? const <String>{};
      for (final literal in _stringLiterals(file.readAsStringSync())) {
        if (!_japanese.hasMatch(literal.value)) continue;
        if (allowed.contains(literal.value)) continue;
        violations.add('$path:${literal.line}: ${literal.value}');
      }
    }

    expect(
      violations,
      isEmpty,
      reason:
          '表示文言は ARB 化すること。表示経路が無いものは理由付きで除外リストへ。\n'
          '${violations.join('\n')}',
    );
  });

  test('除外リストのファイルが実在する（陳腐化検出）', () {
    for (final path in [..._excludedFiles.keys, ..._excludedLiterals.keys]) {
      expect(File(path).existsSync(), isTrue, reason: '$path が無い');
    }
  });
}
