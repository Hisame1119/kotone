# 翻訳用語集（glossary）

表示言語の翻訳はこの用語集に従う。新しい定訳を決めたら、翻訳と同じ変更で
ここへ追記する。原文は日本語テンプレート（app_ja.arb）と英語（app_en.arb）の
両方を参照して訳す。日本語の省略・含意は英語で補い、英語の言い回しには
引きずられない。短いラベルはテンプレート ARB の `@キー` メタデータ
（表示画面・品詞・プレースホルダの意味）を根拠にする。

言語追加の手順は報告書の「翻訳担当への引き継ぎ」を参照。対象言語の
定訳・文体は、その言語の翻訳に入る前にこのファイルへ確定してから訳す。

## 核用語（日英定義）

| 日本語 | English | 定義・使い分け |
| --- | --- | --- |
| 歌詞 | lyrics | 曲に付く歌詞本文。同期歌詞は synced lyrics、単語同期は word-synced |
| 対訳 | translation | 歌詞データに付属する翻訳行。UI の翻訳や自動翻訳とは区別する。自動翻訳は machine translation |
| ローマ字・読み仮名 | romanization / reading | 原文の読みをラテン文字等で示す行。音訳全般は transliteration |
| キュー | queue | 次に再生する曲の並び。再生キューは playback queue |
| プレイリスト | playlist | 曲のまとまり。保存先としての登録も playlist |
| アルバム | album | 収録アルバム |
| ライブラリ | library | 利用者の保存済みコンテンツ全体 |
| ダウンロード | download | 端末への保存。名詞は downloads、動詞は download。オフライン保存も同じ行為を指す |
| オフライン | offline | 通信なしで再生できる状態。オフラインミックスは Offline Mix（固有名詞） |
| スマートダウンロード | smart downloads | ライブラリ分と Offline Mix を自動で端末へ保存する仕組み |
| 提供元 | provider | 歌詞の取得先サービス。歌詞提供元は lyrics provider |
| 投票 | vote / voting | Unison 歌詞への高評価・低評価。スコアは score |
| 再生速度 | playback speed | 0.5x〜2.0x の再生倍率 |
| 省電力モード | low power mode | 描画負荷を落とす表示モード。発熱時の自動切替は auto low power |
| 曲 | song | 1曲を指す一般語。件数は songs。track は技術的な文脈（音声トラック等）だけ |
| アーティスト | artist | 演奏者・歌手 |
| スリープタイマー | sleep timer | 指定時間後に再生を止める機能 |
| キャッシュ | cache | 端末内の歌詞キャッシュ等。ダウンロード済み曲とは区別する |
| バックアップ | backup | 設定の書き出し・取り込み。エクスポートは export、インポートは import |
| ログイン / ログアウト | sign in / sign out | YouTube Music アカウントへの接続。連携は connection、連携済みは connected |
| 検索 | search | 曲・アーティスト・アルバムの検索 |
| 設定 | settings | アプリ設定全体。項目名は名詞で揃える |
| アカウント | account | YouTube Music / Google アカウント |
| フィードバック | feedback | 問題報告・診断ログの入口 |
| 更新履歴 | changelog | 版ごとの更新内容。更新情報そのものは release notes |
| 音質 | audio quality | 高音質は high quality（Premium） |
| テーマ | theme | 外観テーマ。アクセントカラーは accent color |
| 同期 | sync | 歌詞の時刻同期と、ライブラリの同期の両方。文脈で区別できる訳にする |
| ムード | mood | ホームのムード別棚。表示ラベルだけ訳し、検索クエリは固定 |
| ジャンル | genre | 検索のジャンル別入口。表示ラベルだけ訳し、検索クエリは固定 |

## 訳さない固有名詞

Kotone、YouTube Music、YouTube、Unison、Better Lyrics（BetterLyrics）、
Offline Mix、Google、Premium、Recap、曲名・アーティスト名・プレイリスト名
などの利用者コンテンツ、鍵 ID やバージョン番号などの識別子。
これらは全ロケールで原文のまま置く。

## 文体方針（共通）

- 短いラベルは品詞を揃える。設定項目名・セクション名は名詞、ボタンは
  動詞（または動詞句）。テンプレートのメタデータに品詞が書かれている
  ものはそれに従う。
- 説明文は1文を短くし、破壊的操作・ログインまわりは結果を明示する
  （「取り消せません」等）。エラー文は原因と次の行動が分かる形にする。
- 感嘆符は使わない。三点リーダは各言語の慣習に従うが、進行中表示は
  省略記号で統一する。
- プレースホルダの語順は言語に合わせて自由に変えてよい。文を
  プレースホルダで分断して連結する前提の訳にしない。
- 数を含む文は ICU 複数形（plural）を言語の規則に合わせて使う。
  `other` のみの訳で済ませない（機械チェックでカテゴリ充足を強制する）。
- 曲名・人名などのプレースホルダ前後で語順・句読点が崩れないよう、
  右から左の言語では必要に応じて双方向分離記号を使う。
- 表示言語の追加は、歌詞の対訳言語・ローマ字設定、YouTube Music への
  検索クエリ、InnerTube のリクエスト言語を変えない。ホームのムード名・
  検索のジャンル名は表示ラベルだけを訳し、クエリ文字列は固定する。

## 数字・表記の決め

- 再生時間の `mm:ss`（残り時間の `-mm:ss` を含む）は全言語でラテン数字・
  左から右のまま固定する。シークバーと再生操作も時間方向として固定し、
  RTL でも反転しない。
- 件数・日付・時刻は表示ロケールの整形（NumberFormat / DateFormat）に従う。
  アラビア語の件数・日付の数字もロケール整形に従い、再生時間だけ例外。
- 容量の単位（MB / GB）、ビットレート（kbps）、バージョン番号、鍵 ID は
  ラテン文字・数字のまま置く。
- パーセントと倍率（1.0x 等）はロケール整形に従う。ただし再生速度の
  選択肢ラベルは現行表記を維持する。

## 言語ごとの定訳・文体

翻訳担当が、その言語の翻訳に入る前にここへ確定する。決めること:
敬体／常体の別（ドイツ語の du/Sie、スペイン語の tú/usted 等は1つに固定）、
核用語の定訳、数字・句読点の決め、短いラベルの品詞の揃え方。

### ko（韓国語）

- 文体: 説明文・通知・エラー文・確認文は丁寧な해요体（〜해요・〜했어요・
  〜할 수 없어요、依頼は〜해 주세요、確認は〜할까요?）に固定する。
  韓国語のアプリUIで最も一般的で、합니다体より柔らかく、반말より丁寧な
  ため。短いラベルは해요体にせず、設定項目名・セクション名は名詞、
  ボタン・メニュー項目は名詞形・動詞の名詞形（닫기、취소、저장、삭제、
  대기열에 추가等）で揃える。感嘆符は使わない。
- 核用語の定訳: 歌詞=가사、対訳=가사 번역（歌詞付属の翻訳行。自動翻訳は기계 번역）、ローマ字=로마자 표기、読み仮名=읽기、
  キュー=대기열（再生キューは재생 대기열）、プレイリスト=재생목록、
  アルバム=앨범、ライブラリ=라이브러리、ダウンロード=다운로드、
  オフライン=오프라인、スマートダウンロード=스마트 다운로드、
  提供元=제공처（歌詞提供元は가사 제공처）、投票=투표、
  再生速度=재생 속도、省電力モード=절전 모드、曲=곡（件数は「{count}곡」）、
  アーティスト=아티스트、スリープタイマー=취침 타이머、キャッシュ=캐시、
  バックアップ=백업、ログイン=로그인、ログアウト=로그아웃、検索=검색、
  設定=설정、アカウント=계정、フィードバック=피드백、
  更新履歴=업데이트 내역、音質=음질、テーマ=테마、同期=동기화、
  ムード=무드（表示ラベルは휴식・집중等の具体名）、ジャンル=장르、
  いいね=좋아요、登録（アーティスト）=구독、クレジット=크레딧、
  単語同期=단어 단위 동기화（行同期=줄 동기화、単語・音節同期は
  단어 단위 / 음절 단위 동기화）、まとまり／コレクション=컬렉션、
  投票の高評価／低評価=추천／비추천（投票そのものは투표）。
- 複数形は `other` のみ（韓国語に複数形カテゴリの区別はない）。
  件数は助数詞곡・개・건を付け、プレースホルダ直後の助詞は
  은(는)・을(를)・이(가) のように両形を併記して語尾の有無に耐える。
- 引用は “ ”、括弧は半角 () で括弧前の空白は入れない（(beta) を含む）。
  区切りは「 · 」、スラッシュは前後に空白を入れる（URL・識別子・
  件数の分数表記は例外）。進行中表示は原文どおり「...」または「…」を保持する。

### zh（中国語・簡体）

- 文体: 簡体字・大陸の用語で統一し、繁体字・台湾/香港の語彙と混ぜない。
  説明文・通知・エラー文・確認文は簡潔な书面寄りの口语（「将〜」「无法〜」
  「请〜」「要〜吗？」、結果の明示は「此操作无法撤销」等）に固定し、
  「您」は使わない。短いラベルは設定項目名・セクション名を名詞、
  ボタン・メニュー項目を動詞・動詞句（关闭、取消、保存、删除、添加到队列等）
  で揃える。感嘆符は使わない。
- 核用語の定訳: 歌詞=歌词、対訳=歌词翻译（歌詞付属の翻訳行。自動翻訳は
  机器翻译、内蔵対訳は内嵌歌词翻译）、ローマ字=罗马字、読み仮名=读音、
  音訳=音译、キュー=队列（再生キューは播放队列）、プレイリスト=播放列表、
  アルバム=专辑、ライブラリ=音乐库、ダウンロード=下载、
  オフライン=离线、スマートダウンロード=智能下载、
  提供元=提供方（歌詞提供元は歌词提供方）、投票=投票、
  再生速度=播放速度、省電力モード=省电模式、曲=歌曲（件数は「{count}首」）、
  アーティスト=艺人、スリープタイマー=睡眠定时器、キャッシュ=缓存、
  バックアップ=备份、ログイン=登录、ログアウト=退出登录、検索=搜索、
  設定=设置、アカウント=账号、フィードバック=反馈、
  更新履歴=更新日志、音質=音质、テーマ=主题、同期=同步、
  ムード=氛围（表示ラベルは放松・专注等の具体名）、ジャンル=流派、
  いいね=喜欢、登録（アーティスト）=订阅、クレジット=制作信息、
  単語同期=单词同步（行同期=逐行同步、単語・音節同期は
  单词 / 音节同步）、まとまり／コレクション=合集、
  投票の高評価／低評価=好评／差评（投票そのものは投票、送信済みは已提交）、
  ミックス／ラジオ=电台、連携=连接（連携済みは已连接）、
  早期アクセス=抢先版（抢先体验は使わない）、履歴=历史记录、
  非公開（プレイリスト）=私人、ログイン情報=登录凭据、
  歌詞の登録=收录（注册は使わない）、この曲=这首歌。
- 複数形は `other` のみ（中国語に複数形カテゴリの区別はない）。
  件数は量詞を付ける（曲は首、設定・キー・リクエストは项／个／条）。
  量詞（项・个・条・首等）の前には空白を入れない（{count}项、{count}+首）。
- 句読点は全角（。、，：；？）を基本とし、引用は “ ”、説明的な括弧は
  全角（）。固有名詞・技術表記・(beta) 等は半角括弧のまま置く。
  区切りは「 · 」、スラッシュは前後に空白を入れる（URL・識別子は例外）。
  漢字とラテン文字・数字の間は読みやすさのため空白を入れることがあるが、
  量詞・単位の前（{count}首、{minutes}分钟）には入れない。
  進行中表示は原文どおり「...」または「…」を保持する。

### zh_Hant（中国語・繁体）

- 文体: 繁体字・台湾の用語で統一し、簡体字・大陸の語彙と混ぜない。
  説明文・通知・エラー文・確認文は簡潔な書面寄りの口語（「將〜」「無法〜」
  「請〜」「要〜嗎？」、結果の明示は「此操作無法復原」等）に固定し、
  「您」は使わない。短いラベルは設定項目名・セクション名を名詞、
  ボタン・メニュー項目を動詞・動詞句（關閉、取消、儲存、刪除、加入佇列等）
  で揃える。感嘆符は使わない。
- 核用語の定訳: 歌詞=歌詞、対訳=歌詞翻譯（歌詞付属の翻訳行。自動翻訳は
  機器翻譯、内蔵対訳は內嵌歌詞翻譯）、ローマ字=羅馬字、読み仮名=讀音、
  音訳=音譯、キュー=佇列（再生キューは播放佇列）、プレイリスト=播放清單、
  アルバム=專輯、ライブラリ=音樂庫、ダウンロード=下載、
  オフライン=離線、スマートダウンロード=智慧型下載、
  提供元=提供者（歌詞提供元は歌詞提供者）、投票=投票、
  再生速度=播放速度、省電力モード=省電模式、曲=歌曲（件数は「{count}首」）、
  アーティスト=藝人、スリープタイマー=睡眠計時器、キャッシュ=快取、
  バックアップ=備份、ログイン=登入、ログアウト=登出、検索=搜尋、
  設定=設定、アカウント=帳號、フィードバック=意見回饋、
  更新履歴=更新紀錄、音質=音質、テーマ=主題、同期=同步、
  ムード=氛圍（表示ラベルは放鬆・專注等の具体名）、ジャンル=類型、
  いいね=喜歡、登録（アーティスト）=訂閱、クレジット=製作資訊、
  単語同期=逐字同步（行同期=逐行同步、単語・音節同期は
  逐字 / 逐音節同步）、まとまり／コレクション=合輯、
  投票の高評価／低評価=正評／負評（投票そのものは投票、送信済みは已送出）、
  ミックス／ラジオ=電台、連携=連結（連携済みは已連結）、
  早期アクセス=搶先版、履歴=歷史紀錄（名詞は紀錄、動詞は記錄）、
  非公開（プレイリスト）=私人、ログイン情報=登入憑證、
  歌詞の登録=收錄、この曲=這首歌。
- 簡体（zh）との語彙差の例: 队列→佇列、播放列表→播放清單、
  设置→設定、账号→帳號、登录／退出登录→登入／登出、搜索→搜尋、
  智能下载→智慧型下載、睡眠定时器→睡眠計時器、缓存→快取、
  默认→預設、文件→檔案、信息→資訊、数据→資料、网络→網路、
  软件→軟體、屏幕→螢幕、菜单→選單、保存→儲存、添加→新增／加入、
  创建→建立、导入／导出→匯入／匯出、链接→連結、查看→檢視、
  刷新→重新整理、加载→載入、提交→送出、反馈→意見回饋、
  历史记录→歷史紀錄、单曲・曲目→歌曲、获取→取得、当前→目前、
  本地→本機、检测→偵測、撤销→復原。字形変換だけで済ませず、
  台湾の言い回し（〜中、尚無、找不到、無法〜等）に合わせる。
- 複数形は `other` のみ（中国語に複数形カテゴリの区別はない）。
  件数は量詞を付ける（曲は首、設定は項、リクエストは則）。
  量詞（項・個・則・首等）の前には空白を入れない（{count}項、{count}首）。
- 句読点は全角（。、，：；？）を基本とし、引用は “ ”、説明的な括弧は
  全角（）。固有名詞・技術表記・(beta) 等は半角括弧のまま置く。
  区切りは「 · 」、スラッシュは前後に空白を入れる（URL・識別子は例外）。
  漢字とラテン文字・数字の間は読みやすさのため空白を入れることがあるが、
  量詞・単位の前（{count}首、{minutes}分鐘）には入れない。
  進行中表示は原文どおり「...」または「…」を保持する。

### ar（アラビア語）

- 文体: 現代標準アラビア語（MSA）に固定し、方言は使わない。
  説明文・通知・エラー文・確認文は簡潔な標準語（「تعذّر〜」「فشل〜」
  「هل تريد〜؟」に相当する疑問形は「〜؟」、「لا يمكن التراجع عن
  هذا الإجراء」で破壊的操作の結果を明示）に固定する。短いラベルは
  設定項目名・セクション名を名詞、ボタン・メニュー項目を動名詞
  （مصدر。إغلاق、إلغاء、حفظ、حذف、الإضافة إلى قائمة الانتظار等）
  で揃える。感嘆符は使わない。
- 核用語の定訳: 歌詞=كلمات الأغنية（同期歌詞はكلمات أغنية متزامنة）、
  対訳=ترجمة كلمات الأغنية（歌詞付属の翻訳行。自動翻訳はالترجمة الآلية、
  内蔵対訳はالترجمة المضمّنة）、ローマ字=النقحرة اللاتينية、
  読み仮名=النطق、音訳=النقحرة、キュー=قائمة الانتظار
  （再生キューはقائمة انتظار التشغيل、キューを閉じるは意味に寄せて
  مسح قائمة الانتظار）、プレイリスト=قائمة تشغيل（複数はقوائم التشغيل）、
  アルバム=ألبوم、ライブラリ=المكتبة、ダウンロード=تنزيل
  （名詞はالتنزيلات、ダウンロード済みはتم تنزيله相当の表現）、
  オフライン=دون اتصال、スマートダウンロード=التنزيل الذكي、
  提供元=المزوّد（歌詞提供元はمزوّد كلمات الأغنية）、投票=التصويت、
  再生速度=سرعة التشغيل、省電力モード=وضع توفير الطاقة、
  曲=أغنية（複数はأغانٍ）、アーティスト=فنان、
  スリープタイマー=مؤقّت النوم、キャッシュ=ذاكرة التخزين المؤقت、
  バックアップ=النسخة الاحتياطية、ログイン=تسجيل الدخول、
  ログアウト=تسجيل الخروج、検索=بحث、設定=الإعدادات、
  アカウント=الحساب、フィードバック=الملاحظات、
  更新履歴=سجل التحديثات、音質=جودة الصوت、テーマ=المظهر、
  同期=المزامنة、ムード=الحالة المزاجية（表示ラベルは具体名）、
  ジャンル=النوع、いいね=إعجاب、登録（アーティスト）=اشتراك、
  クレジット=الاعتمادات、単語同期=مزامنة على مستوى الكلمة
  （行同期=مزامنة على مستوى السطر、単語・音節同期は
  مزامنة على مستوى الكلمة / المقطع）、まとまり／コレクション=مجموعة、
  投票の高評価／低評価=تصويت إيجابي／تصويت سلبي（投票そのものはالتصويت）、
  ミックス／ラジオ=راديو（開始失敗も含めالمزيجは使わない）、
  連携=الاتصال／الربط（連携済みはمتصل）、早期アクセス=الوصول المبكر、
  履歴=السجل、非公開（プレイリスト）=خاصة（قائمة تشغيلに性数一致。限定公開=غير مدرجة、公開=عامة）、
  ログイン情報=بيانات تسجيل الدخول、この曲=هذه الأغنية。
- 複数形は zero / one / two / few / many / other の6カテゴリを全て書く。
  two は数値を表示せず双数のみで示し、格は文脈に合わせる
  （主語・独立表示は主格 أغنيتان・دقيقتان・طلبان、目的語・
  前置詞の後は対格／属格 أغنيتين・دقيقتين・إعدادين・مفتاحين。
  例: قبل دقيقتين、حتى أغنيتين、بدأ تنزيل أغنيتين、
  残り時間は تبقّت دقيقتان／ثانيتان）。
  two 以外は数値を表示し、名詞の形をカテゴリで変える
  （曲: zero/one/other=أغنية、few=أغانٍ、many=أغنيةً。
  分・時間・秒も many は単数対格のタンウィーン
  （دقيقةً・ساعةً・ثانيةً）、設定・リクエスト・日・キーも
  many は إعدادًا・طلبًا・يومًا・مفتاحًا に統一する。
  few は複数形（دقائق・ساعات・أيام・ثوانٍ・إعدادات・
  طلبات・مفاتيح）にする）。
- 数字はロケール整形に従う。再生時間の mm:ss はラテン数字・LTR固定
  （「数字・表記の決め」参照）。容量・ビットレート・バージョン・
  鍵ID・パーセント・倍率（1.0x等）のリテラル表記はラテン文字・数字の
  まま置く。
- 句読点はアラビア語の慣習（、は「،」、?は「؟」）を使い、引用は
  「« »」、区切りは「 · 」、スラッシュは前後に空白を入れる
  （URL・識別子は例外）。進行中表示は原文どおり「...」または「…」を保持する。
- 曲名・人名・提供元名・設定キー名などのプレースホルダは、前後の
  語順・句読点が崩れないよう双方向分離記号（FSI U+2068 / PDI U+2069）
  で囲む。固有名詞（Kotone、YouTube Music、Unison、Offline Mix等）は
  ラテン文字のまま置き、文頭・文末でも方向が崩れないよう前置詞や
  語順で調整する。

### es（スペイン語）

- 文体: 地域中立のスペイン語に固定し、特定地域の語彙
  （vosotros、ordenador／computadora、móvil／celular、coche／carro等）は
  使わず、端末は dispositivo、PCはそのままPCとする。二人称は tú に固定し
  （usted は使わない。依頼・案内は Pega〜、Inicia sesión〜、Espera〜等の
  tú の命令形、所有は tu／tus）、複数への呼びかけは避ける。
  説明文・通知・エラー文・確認文は簡潔な文にし、破壊的操作は
  「Esta acción no se puede deshacer」で結果を明示する。短いラベルは
  設定項目名・セクション名を名詞、ボタン・メニュー項目を不定詞
  （Cerrar、Cancelar、Guardar、Eliminar、Agregar a la cola等）で揃え、
  状態表示は形容詞・名詞句にする。感嘆符は使わない（¡ も使わない）。
  ラベルは文頭大文字（sentence case）とし、固有名詞以外は
  単語ごとに大文字化しない。
- 核用語の定訳: 歌詞=letra（カテゴリ・タブ名は Letra、本文では
  la letra／las letras）、対訳=traducción de la letra
  （歌詞付属の翻訳行。自動翻訳は traducción automática、
  内蔵対訳は traducción incluida）、ローマ字=romanización、
  読み仮名=lectura、音訳=transliteración、キュー=cola
  （再生キューは cola de reproducción、キューを閉じるは意味に寄せて
  Vaciar la cola）、プレイリスト=lista de reproducción
  （複数は listas de reproducción）、アルバム=álbum、
  ライブラリ=biblioteca、ダウンロード=descarga（名詞の複数は descargas、
  動詞は descargar、ダウンロード済みは descargado／descargada）、
  オフライン=sin conexión（オフラインダウンロードは
  descargas sin conexión）、スマートダウンロード=descargas inteligentes、
  提供元=proveedor（歌詞提供元は proveedor de letras）、投票=votación
  （動詞は votar）、再生速度=velocidad de reproducción、
  省電力モード=modo de ahorro de energía、曲=canción（複数は canciones）、
  アーティスト=artista、スリープタイマー=temporizador de apagado、
  キャッシュ=caché、バックアップ=copia de seguridad
  （エクスポートは exportar、インポートは importar）、
  ログイン=iniciar sesión、ログアウト=cerrar sesión、検索=buscar
  （名詞は búsqueda）、設定=configuración（設定画面・アプリ全体の設定を指す場合。
  ajustes は使わない。ただし個別の設定項目・調整を指す場合は
  ajuste／ajustes を
  使ってよい。例: Ajuste general de sincronización、{count} ajuste(s)、
  solo se restauró el ajuste del ícono）、
  アカウント=cuenta、フィードバック=comentarios、
  更新履歴=registro de cambios、音質=calidad de audio、テーマ=tema、
  同期=sincronización、ムード=estado de ánimo
  （表示ラベルは Relajación・Concentración 等の具体名）、ジャンル=género、
  いいね=Me gusta、登録（アーティスト）=suscribirse
  （登録済みは Suscripción activa、解除は cancelar la suscripción）、
  クレジット=créditos、単語同期=sincronización palabra por palabra
  （行同期=sincronización por línea、単語・音節同期は
  sincronización por palabra/sílaba）、まとまり／コレクション=colección、
  投票の高評価／低評価=voto positivo／voto negativo
  （投票そのものは votación、スコアは puntos）、
  ミックス／ラジオ=radio（開始失敗も含め mezcla は使わない）、
  連携=conexión（連携済みは conectado）、早期アクセス=acceso anticipado、
  履歴=historial、非公開（プレイリスト）=privada
  （lista de reproducción に性数一致。限定公開=no listada、公開=pública）、
  ログイン情報=datos de inicio de sesión、この曲=esta canción、
  アイコン=ícono、動画=videos。
- 複数形は one / many / other の3カテゴリを全て書く
  （many は百万単位の数で、名詞の形は other と同じ複数形にする。
  例: {count} canción／canciones／canciones）。
  件数は全カテゴリで数値を表示する。
- 数字・日付・パーセントはロケール整形に従う
  （パーセントは「100 %」と空白を入れる）。再生時間の mm:ss は
  ラテン数字・LTR固定（「数字・表記の決め」参照）。容量・
  ビットレート・バージョン・鍵ID・倍率（1.0x等）のリテラル表記は
  ラテン文字・数字のまま置く。
- 句読点はスペイン語の慣習（疑問文は ¿〜? で囲む）を使い、引用は
  「« »」、区切りは「 · 」、スラッシュは前後に空白を入れる
  （URL・識別子・単語/音節のような複合表記は例外）。
  進行中表示は原文どおり「...」または「…」を保持する。
  性数一致は名詞の性に合わせる（lista は女性形で privada／pública、
  曲・歌詞・ダウンロード済み等の形容詞も対象名詞に合わせる）。
  アーティスト等の性が定まらない対象は、性別を決めつけない言い回しにする。

### pt（ポルトガル語）

- 文体: ブラジル寄りの語彙・綴りを基本とし、pt-PT でも読める範囲に
  収める（tela、baixar／download、configurações、salvar、excluir、
  buscar、celular、arquivo、guia、inscrever-se、curtir 等のブラジル寄りの
  語は使うが、ブラジルでしか通じない俗語・略語は使わない。端末は
  dispositivo、PCはそのままPCとする）。二人称は você に固定し
  （tu／o senhor／a senhora は使わない。依頼・案内は Cole〜、Faça login〜、
  Aguarde〜、Insira〜等の você の命令形、所有は seu／sua）、
  複数への呼びかけは避ける。説明文・通知・エラー文・確認文は簡潔な文にし、
  破壊的操作は「Esta ação não pode ser desfeita」で結果を明示する。
  短いラベルは設定項目名・セクション名を名詞、ボタン・メニュー項目を
  不定詞（Fechar、Cancelar、Salvar、Excluir、Adicionar à fila等）で揃え、
  状態表示は形容詞・名詞句にする。感嘆符は使わない。
  ラベルは文頭大文字（sentence case）とし、固有名詞以外は
  単語ごとに大文字化しない。
- 核用語の定訳: 歌詞=letra（カテゴリ・タブ名は Letra、本文では
  a letra／as letras）、対訳=tradução da letra
  （歌詞付属の翻訳行。自動翻訳は tradução automática、
  内蔵対訳は tradução incluída）、ローマ字=romanização、
  読み仮名=leitura、音訳=transliteração、キュー=fila
  （再生キューは fila de reprodução、キューを閉じるは意味に寄せて
  Limpar a fila）、プレイリスト=lista de reprodução
  （複数は listas de reprodução）、アルバム=álbum、
  ライブラリ=biblioteca、ダウンロード=download（名詞の複数は downloads、
  動詞は baixar、ダウンロード済みは baixado／baixada）、
  オフライン=offline（オフラインダウンロードは downloads offline）、
  スマートダウンロード=downloads inteligentes、
  提供元=provedor（歌詞提供元は provedor de letras）、投票=votação
  （動詞は votar）、再生速度=velocidade de reprodução、
  省電力モード=modo de economia de energia、曲=música（複数は músicas）、
  アーティスト=artista、スリープタイマー=temporizador de sono、
  キャッシュ=cache、バックアップ=backup
  （エクスポートは exportar、インポートは importar）、
  ログイン=fazer login、ログアウト=sair、検索=buscar
  （名詞は busca）、設定=configurações（設定画面・アプリ全体の設定を
  指す場合。definições は使わない。ただし個別の設定項目・調整を指す場合は
  ajuste／ajustes を使ってよい。例: Ajuste geral de sincronização、
  {count} ajuste(s)、apenas o ajuste do ícone foi restaurado）、
  アカウント=conta、フィードバック=feedback、
  更新履歴=histórico de alterações、音質=qualidade de áudio、テーマ=tema、
  同期=sincronização、ムード=humor
  （表示ラベルは Relaxar・Foco 等の具体名）、ジャンル=gênero、
  いいね=curtir（いいね済みは curtida）、登録（アーティスト）=inscrever-se
  （登録済みは Inscrição ativa、解除は cancelar a inscrição）、
  クレジット=créditos、単語同期=sincronização palavra por palavra
  （行同期=sincronização por linha、単語・音節同期は
  sincronização por palavra/sílaba）、まとまり／コレクション=coleção、
  投票の高評価／低評価=votar positivo／votar negativo
  （投票そのものは votação、送信・取消等の状態表示は
  voto positivo／voto negativo、スコアは pontuação）、
  ミックス／ラジオ=rádio（開始失敗も含め mix は使わない）、
  連携=conexão（連携済みは conectado）、早期アクセス=acesso antecipado、
  履歴=histórico、非公開（プレイリスト）=privada
  （lista de reprodução に性数一致。限定公開=não listada、公開=pública）、
  ログイン情報=dados de login、この曲=esta música、
  アイコン=ícone、動画=vídeos。
- 複数形は one / many / other の3カテゴリを全て書く
  （many は百万単位の数で、名詞の形は other と同じ複数形にする。
  例: {count} música／músicas／músicas）。
  件数は全カテゴリで数値を表示する。
- 数字・日付・パーセントはロケール整形に従う
  （パーセントは「100%」と空白を入れない）。再生時間の mm:ss は
  ラテン数字・LTR固定（「数字・表記の決め」参照）。容量・
  ビットレート・バージョン・鍵ID・倍率（1.0x等）のリテラル表記は
  ラテン文字・数字のまま置く。
- 句読点はポルトガル語の慣習（疑問文は 〜? のみで囲まない）を使い、引用は
  「“ ”」、区切りは「 · 」、スラッシュは前後に空白を入れる
  （URL・識別子・palavra/sílaba のような複合表記は例外）。
  進行中表示は原文どおり「...」または「…」を保持する。
  性数一致は名詞の性に合わせる（lista は女性形で privada／pública、
  曲・歌詞・ダウンロード済み等の形容詞も対象名詞に合わせる）。
  アーティスト等の性が定まらない対象は、性別を決めつけない言い回しにする。

### fr（フランス語）

- 文体: 地域を特定しない標準フランス語に固定し、二人称は tu に固定する
  （vous は使わない。依頼・案内は Colle〜、Connecte-toi〜、Patiente〜、
  Saisis〜等の tu の命令形、所有は ton／ta／tes）。複数への呼びかけは
  避ける。説明文・通知・エラー文・確認文は簡潔な文にし、破壊的操作は
  「Cette action est irréversible」等で結果を明示する。短いラベルは
  設定項目名・セクション名を名詞句（Paramètres des paroles、
  Vitesse de lecture、Sauvegarde des paramètres等）、ボタン・
  メニュー項目を不定詞（Fermer、Annuler、Enregistrer、Supprimer、
  Ajouter à la file d’attente等）で揃え、状態表示は形容詞・名詞句に
  する。感嘆符は使わない。ラベルは文頭大文字（sentence case）とし、
  固有名詞以外は単語ごとに大文字化しない。アポストロフィは
  タイポグラフィ用（’）を使う。
- 核用語の定訳: 歌詞=paroles（カテゴリ・タブ名は Paroles、単数扱いの
  文脈でも複数形の paroles を使う）、対訳=traduction des paroles
  （歌詞付属の翻訳行。自動翻訳は traduction automatique、
  内蔵対訳は traduction intégrée）、ローマ字=romanisation、
  読み仮名=lecture、音訳=translittération、キュー=file d’attente
  （再生キューは file de lecture、キューを閉じるは意味に寄せて
  Vider la file d’attente）、プレイリスト=liste de lecture
  （複数は listes de lecture。playlist は使わない）、アルバム=album、
  ライブラリ=bibliothèque、ダウンロード=téléchargement（名詞の複数は
  téléchargements、動詞は télécharger、ダウンロード済みは
  téléchargé／téléchargée）、オフライン=hors ligne
  （オフラインダウンロードは téléchargements hors ligne）、
  スマートダウンロード=téléchargements intelligents、
  提供元=fournisseur（歌詞提供元は fournisseur de paroles）、
  投票=vote（動詞は voter）、再生速度=vitesse de lecture、
  省電力モード=mode d’économie d’énergie、曲=chanson（複数は chansons）、
  アーティスト=artiste、スリープタイマー=minuteur de veille、
  キャッシュ=cache、バックアップ=sauvegarde
  （エクスポートは exporter、インポートは importer）、
  ログイン=se connecter（名詞は connexion）、ログアウト=se déconnecter、
  検索=recherche（動詞・タブ名は Rechercher）、
  設定=paramètres（設定画面・アプリ全体の設定を指す場合。réglages は
  使わない。ただし個別の設定項目・調整を指す場合は réglage／réglages を
  使ってよい。例: Réglage général de la synchronisation、
  {count} réglage(s)、seul le réglage d’icône a été restauré）、
  アカウント=compte、フィードバック=retours
  （設定カテゴリ名は Retours。commentaires は使わない）、
  更新履歴=historique des modifications、音質=qualité audio、テーマ=thème、
  同期=synchronisation、ムード=ambiance
  （表示ラベルは Détente・Concentration 等の具体名）、ジャンル=genre、
  いいね=J’aime（解除は Retirer le « J’aime »）、
  登録（アーティスト）=s’abonner
  （登録済みは Abonnement actif、解除は se désabonner）、
  クレジット=crédits、単語同期=synchronisation mot à mot
  （行同期=synchronisation par ligne、単語・音節同期は
  synchronisation mot/syllabe）、まとまり／コレクション=collection、
  投票の高評価／低評価=vote positif／vote négatif
  （投票そのものは vote、動作ラベルは Donner un vote positif／négatif、
  スコアは score）、ミックス／ラジオ=radio（開始失敗も含め mix は
  使わない）、連携=connexion（連携済みは connecté。ただし
  アカウント連携は associer／associé を使ってよい。例:
  Associer le compte YouTube Music、Compte associé）、
  早期アクセス=accès anticipé、履歴=historique、
  非公開（プレイリスト）=privée（liste de lecture に性数一致。
  限定公開=non répertoriée、公開=publique）、
  ログイン情報=informations de connexion、この曲=cette chanson、
  アイコン=icône、動画=vidéos、端末=appareil、画面=écran。
- 複数形は one / many / other の3カテゴリを全て書く
  （one は0と1の両方に当たるため名詞・形容詞・動詞は単数形にする。
  例: {count} chanson／chansons／chansons。many は百万単位の数で、
  名詞の形は other と同じ複数形にする）。件数は全カテゴリで数値を
  表示する。
- 数字・日付・パーセントはロケール整形に従う
  （パーセントは「100 %」と細いノーブレークスペースを入れる）。
  再生時間の mm:ss はラテン数字・LTR固定（「数字・表記の決め」参照）。
  容量・ビットレート・バージョン・鍵ID・倍率（1.0x等）のリテラル表記は
  ラテン文字・数字のまま置く。
- 句読点はフランス語の慣習に従い、疑問符・コロン・セミコロンの前と
  引用符「« »」の内側には細いノーブレークスペース（U+202F）を入れる
  （URL・時刻・識別子の中のコロンは例外）。区切りは「 · 」、
  スラッシュは前後に空白を入れる（URL・識別子・mot/syllabe のような
  複合表記は例外）。進行中表示は原文どおり「...」または「…」を保持する。
  性数一致は名詞の性に合わせる（liste は女性形で privée／publique、
  chanson・paroles・téléchargé 等の形容詞・分詞も対象名詞に合わせる）。
  アーティスト等の性が定まらない対象や、まとまり名のように性が
  定まらないプレースホルダは、性別を決めつけない言い回しにする。

### de（ドイツ語）

- 文体: 地域を特定しない標準ドイツ語に固定し、二人称は du に固定する
  （Sie は使わない。依頼・案内は Melde dich〜、Füge〜 ein、Gib〜 ein、
  Warte〜等の du の命令形、所有は dein／deine）。複数への呼びかけは
  避ける。説明文・通知・エラー文・確認文は簡潔な文にし、破壊的操作は
  「Dies kann nicht rückgängig gemacht werden」等で結果を明示する。
  短いラベルは設定項目名・セクション名を名詞句
  （Songtext-Einstellungen、Wiedergabegeschwindigkeit、
  Sicherung der Einstellungen等）、ボタン・メニュー項目を不定詞
  （Schließen、Abbrechen、Speichern、Löschen、Zur Warteschlange
  hinzufügen等）で揃え、状態表示は形容詞・名詞句にする。
  感嘆符は使わない。名詞はドイツ語の慣習どおり大文字で書き、
  ラベルの文頭も大文字にする。引用は「„ “」を使う。
- 複合語の長さ対策: ドイツ語は複合語が長くなりやすいため、短い定訳が
  あるものはそちらを優先し（Songtext、Warteschlange、Bibliothek、
  Energiesparmodus等）、名詞を3つ以上つなげた複合語は避けて
  ハイフンで区切るか前置詞句にする（Songtext-Anbieter、
  Sicherung der Einstellungen、Übersetzung des Songtexts等）。
  Wiedergabegeschwindigkeit のように定着した複合語はそのまま使う。
  省略形（Min.／Sek.等）はタイマーの選択肢・残り時間など
  幅が限られる表示だけに使う。
- 核用語の定訳: 歌詞=Songtext（カテゴリ・タブ名も Songtext）、
  対訳=Übersetzung des Songtexts（歌詞付属の翻訳行。文脈で明らかな
  短いラベルでは Übersetzung。自動翻訳は maschinelle Übersetzung、
  内蔵対訳は enthaltene Übersetzung）、ローマ字=Romanisierung、
  読み仮名=Lesung、音訳=Transliteration、キュー=Warteschlange
  （再生キューは Wiedergabe-Warteschlange、キューを閉じるは意味に
  寄せて Warteschlange leeren）、プレイリスト=Wiedergabeliste
  （複数は Wiedergabelisten。Playlist は使わない）、アルバム=Album
  （複数は Alben）、ライブラリ=Bibliothek、ダウンロード=Download
  （名詞の複数は Downloads、動詞は herunterladen、ダウンロード済みは
  heruntergeladen）、オフライン=offline（オフラインダウンロードは
  Offline-Downloads）、スマートダウンロード=intelligente Downloads、
  提供元=Anbieter（歌詞提供元は Songtext-Anbieter）、投票=Abstimmung
  （動詞は abstimmen）、再生速度=Wiedergabegeschwindigkeit、
  省電力モード=Energiesparmodus、曲=Song（複数は Songs）、
  アーティスト=Künstler（複数も Künstler。性が定まらない文脈でも
  この形で統一する）、スリープタイマー=Sleep-Timer、キャッシュ=Cache、
  バックアップ=Sicherung（エクスポートは exportieren、インポートは
  importieren）、ログイン=anmelden（名詞は Anmeldung）、
  ログアウト=abmelden、検索=Suche（動詞は suchen）、
  設定=Einstellungen（個別の設定項目も Einstellung／Einstellungen）、
  アカウント=Konto、フィードバック=Feedback、
  更新履歴=Änderungsverlauf（リリースノートは Versionshinweise）、
  音質=Audioqualität、テーマ=Design（Designmodus）、同期=Synchronisierung
  （動詞は synchronisieren）、ムード=Stimmung
  （表示ラベルは Entspannung・Konzentration 等の具体名）、
  ジャンル=Genre、いいね=„Gefällt mir“（解除は „Gefällt mir“ entfernen）、
  登録（アーティスト）=abonnieren（登録済みは Abonniert、解除は
  Abo beenden）、クレジット=Credits、単語同期=wortgenau synchronisiert
  （行同期は zeilengenau synchronisiert、単語・音節同期は
  Wort-/Silbensynchronisierung）、まとまり／コレクション=Sammlung、
  投票の高評価／低評価=positive Stimme／negative Stimme
  （投票そのものは Abstimmung、動作ラベルは positiv／negativ bewerten、
  スコアは Punktestand）、ミックス／ラジオ=Radio
  （開始失敗の通知だけ Mix を使ってよい）、連携=Verbindung
  （連携済みは verbunden。アカウント連携の動作は verbinden／verknüpfen）、
  早期アクセス=Vorabzugang、履歴=Verlauf（再生履歴は Wiedergabeverlauf）、
  公開設定（フィールド名）=Sichtbarkeit、非公開（プレイリスト）=Privat
  （限定公開=Nicht gelistet、公開=Öffentlich）、ログイン情報=Anmeldedaten、この曲=dieser Song、
  アイコン=Symbol（アプリアイコンは App-Symbol）、動画=Videos、
  端末=Gerät、画面=Bildschirm。
- 複数形は one / other の2カテゴリを全て書く
  （one は1だけに当たるため名詞・形容詞・動詞は単数形にする。
  例: {count} Song／Songs、{count} Einstellung／Einstellungen）。
  件数は両カテゴリで数値を表示する。
- 数字・日付・パーセントはロケール整形に従う
  （パーセントは「100 %」とノーブレークスペースを入れる）。
  再生時間の mm:ss はラテン数字・LTR固定（「数字・表記の決め」参照）。
  容量・ビットレート・バージョン・鍵ID・倍率（1.0x等）のリテラル表記は
  ラテン文字・数字のまま置く。
- 句読点はドイツ語の慣習に従い、疑問符・コロンの前に空白は入れない
  （URL・時刻・識別子の中のコロンも同様）。区切りは「 · 」、
  スラッシュは前後に空白を入れる（URL・識別子・Wort-/Silben- のような
  複合表記は例外）。進行中表示は原文どおり「...」または「…」を保持する。
  形容詞・分詞の語尾は対象名詞の性・数に合わせる
  （Wiedergabeliste は女性形、Song は男性形、Bibliothek は女性形等）。
  アーティスト等の性が定まらない対象や、まとまり名のように性が
  定まらないプレースホルダは、性別を決めつけない言い回しにする。

- 通読レビュー（全646キー、ネイティブ確認なし）反映: 起動時のページは
  Seite beim Start（Startseite はホームと混同するため使わない）、
  シャッフルは Zufallswiedergabe、リピートは Wiederholung で統一し、
  再生可能は abspielbar、同期なし（プレーン）は Ohne Synchronisierung、
  フォールバックは Ausweichoption、更新の受け取り方は Update-Kanal、
  洋楽ポップスは Internationaler Pop とする。冠詞は省略せず
  （Zu einer Wiedergabeliste hinzufügen、In der Bibliothek speichern等）、
  対格の必要な箇所は格を合わせる（deinen Benutzernamen）。
  beta 表記は小文字で統一する。

### it（イタリア語）

- 文体: 地域を特定しない標準イタリア語に固定し、二人称は tu に固定する
  （Lei は使わない。依頼・案内は Incolla〜、Accedi〜、Inserisci〜、
  Attendi〜等の tu の命令形、所有は tuo／tua／tuoi／tue）。複数への
  呼びかけは避ける。説明文・通知・エラー文・確認文は簡潔な文にし、
  破壊的操作は「Questa azione non può essere annullata」等で結果を
  明示する。短いラベルは設定項目名・セクション名を名詞句
  （Impostazioni dei testi、Velocità di riproduzione、Backup delle
  impostazioni等）、ボタン・メニュー項目を tu の命令形
  （Chiudi、Annulla、Salva、Elimina、Aggiungi alla coda等）で揃え、
  状態表示は形容詞・名詞句にする。感嘆符は使わない。ラベルは文頭
  大文字（sentence case）とし、固有名詞以外は単語ごとに大文字化
  しない。アポストロフィはタイポグラフィ用（’）を使う。
- 核用語の定訳: 歌詞=testi（カテゴリ・タブ名は Testi。単数の testo は
  使わない）、対訳=traduzione dei testi（歌詞付属の翻訳行。文脈で
  明らかな短いラベルでは traduzione。自動翻訳は traduzione
  automatica、内蔵対訳は traduzione integrata）、
  ローマ字=romanizzazione、読み仮名=lettura、音訳=traslitterazione、
  キュー=coda（再生キューは coda di riproduzione、キューを閉じるは
  意味に寄せて Svuota la coda）、プレイリスト=playlist
  （複数も playlist。lista di riproduzione は使わない）、
  アルバム=album（複数も album）、ライブラリ=libreria、
  ダウンロード=download（名詞。複数も download、動詞は scaricare、
  ダウンロード済みは scaricato／scaricata）、オフライン=offline
  （オフラインダウンロードは download offline）、
  スマートダウンロード=download intelligenti、
  提供元=fornitore（歌詞提供元は fornitore dei testi）、
  投票=votazione（動詞は votare、1票は voto）、
  再生速度=velocità di riproduzione、
  省電力モード=modalità di risparmio energetico、曲=brano
  （複数は brani。canzone は使わない）、アーティスト=artista
  （複数は artisti）、スリープタイマー=timer di spegnimento、
  キャッシュ=cache、バックアップ=backup（エクスポートは esportare、
  インポートは importare）、ログイン=accedi（名詞は accesso）、
  ログアウト=Esci dall’account、検索=ricerca（動詞・タブ名は Cerca）、
  設定=impostazioni（個別の設定項目も impostazione／impostazioni）、
  アカウント=account、フィードバック=feedback、
  更新履歴=registro delle modifiche（リリースノートは note di
  rilascio）、音質=qualità audio、テーマ=tema、
  同期=sincronizzazione、ムード=atmosfera（表示ラベルは Relax・
  Concentrazione 等の具体名）、ジャンル=genere、いいね=Mi piace
  （解除は Rimuovi "Mi piace"）、登録（アーティスト）=iscriviti
  （登録済みは Iscrizione attiva、解除は Annulla l’iscrizione）、
  クレジット=crediti、単語同期=sincronizzazione parola per parola
  （行同期は sincronizzazione per riga、単語・音節同期は
  sincronizzazione parola/sillaba）、まとまり／コレクション=raccolta、
  投票の高評価／低評価=voto positivo／voto negativo（動作ラベルは
  Dai un voto positivo／negativo、スコアは punteggio）、
  ミックス／ラジオ=radio（開始失敗も含め mix は使わない）、
  連携=collegamento（連携済みは collegato。アカウント連携の動作は
  collega／collegato）、早期アクセス=accesso anticipato、
  履歴=cronologia、公開設定（フィールド名）=visibilità、
  非公開（プレイリスト）=privata（playlist に性数一致。限定公開=
  non in elenco、公開=pubblica）、ログイン情報=dati di accesso、
  この曲=questo brano、アイコン=icona、動画=video、端末=dispositivo、
  画面=schermo、シャッフル=riproduzione casuale、リピート=ripetizione
  （動作ラベルは Ripeti）。区切りは「 · 」とする。
- 複数形は one / many / other の3カテゴリを全て書く
  （one は1だけに当たるため名詞・形容詞・動詞は単数形にする。
  例: {count} brano／brani／brani。0は other に入る。many は
  百万単位の数で、名詞の形は other と同じ複数形にする）。
  件数は全カテゴリで数値を表示する。
- 数字・日付・パーセントはロケール整形に従う
  （パーセントは「100%」と空白を入れない）。再生時間の mm:ss は
  ラテン数字・LTR固定（「数字・表記の決め」参照）。容量・
  ビットレート・バージョン・鍵ID・倍率（1.0x等）のリテラル表記は
  ラテン文字・数字のまま置く。
- 句読点はイタリア語の慣習に従い、疑問符・コロンの前に空白は
  入れない（URL・時刻・識別子の中のコロンも同様）。引用は
  二重引用符「" "」を使う。スラッシュは前後に空白を入れる
  （URL・識別子・parola/sillaba のような複合表記は例外）。
  進行中表示は原文どおり「...」または「…」を保持する。
  性数一致は名詞の性に合わせる（playlist は女性形で privata／
  pubblica、brano は男性形、libreria・raccolta は女性形等）。
  アーティスト等の性が定まらない対象や、まとまり名のように性が
  定まらないプレースホルダは、性別を決めつけない言い回しにする。
  beta 表記は小文字で統一する。
- 通読レビュー（全646キー、ネイティブ確認なし）反映: 性が定まらない
  {title} を主語にした完了通知は名詞形の中立表現にする
  （Fissaggio／Rimozione／Salvataggio di "{title}" … completato／
  completata。性数一致は名詞側に合わせる）。歌詞なしは
  Testi non disponibili、提供元で見つからない場合は Testi non
  trovati per questo brano su {provider} とする。上級者向けは
  Opzioni avanzate: 〜、登録失敗は Impossibile completare
  l’iscrizione、関連なしは Nessun contenuto correlato とする。
  一般カテゴリは Generale、最終更新は Ultimo aggiornamento、
  エラーコードは codice {code}、バックアップ検証で {key} 自体が
  主語になる文は Il valore di {key} 〜 で揃える。ムード楽曲は
  brani per l’atmosfera、空表示は Ancora nessun elemento 〜 とする。

### ru（ロシア語）

- 文体: 地域を特定しない標準ロシア語に固定し、二人称は вы に固定する
  （ты は使わない。依頼・案内は Вставьте〜、Войдите〜、Введите〜等の
  вы の命令形、所有は ваш／ваша／ваше／ваши）。説明文・通知・
  エラー文・確認文は簡潔な文にし、破壊的操作は「Это действие нельзя
  отменить」等で結果を明示する。短いラベルは設定項目名・セクション名を
  名詞句（Настройки текста песни、Скорость воспроизведения、
  Резервная копия настроек等）、ボタン・メニュー項目を不定形
  （Закрыть、Отмена、Сохранить、Удалить、Добавить в очередь等）で
  揃え、状態表示は形容詞・名詞句にする。感嘆符は使わない。ラベルは
  文頭大文字（sentence case）とし、固有名詞以外は単語ごとに大文字化
  しない。引用は « » を使う。区切りは「 · 」とする。
- 核用語の定訳: 歌詞=текст песни（カテゴリ名は Текст песни、タブ名は
  短く Текст）、対訳=перевод текста песни（歌詞付属の翻訳行。
  自動翻訳は машинный перевод、内蔵対訳は встроенный перевод）、
  ローマ字=романизация、読み仮名=чтение、音訳=транслитерация、
  キュー=очередь（再生キューは очередь воспроизведения、
  キューを閉じるは意味に寄せて Очистить очередь）、
  プレイリスト=плейлист（複数は плейлисты）、アルバム=альбом、
  ライブラリ=библиотека、ダウンロード=загрузка（名詞。複数は
  загрузки、動詞は скачать、ダウンロード済みは скачанный／
  скачанная／скачанные）、オフライン=офлайн（オフラインダウンロードは
  офлайн-загрузки）、スマートダウンロード=умные загрузки、
  提供元=источник（歌詞提供元は источник текста песни）、
  投票=голосование（動詞は голосовать、1票は голос）、
  再生速度=скорость воспроизведения、
  省電力モード=режим энергосбережения、曲=песня（複数は песни、
  трек は技術的な文脈と「この曲」の言い換えのみ）、
  アーティスト=исполнитель、スリープタイマー=таймер сна、
  キャッシュ=кэш、バックアップ=резервная копия（エクスポートは
  экспортировать、インポートは импортировать）、ログイン=войти
  （名詞は вход）、ログアウト=выйти из аккаунта、検索=поиск
  （動詞・ボタンは найти）、設定=настройки（個別の設定項目も
  настройка／настройки）、アカウント=аккаунт、
  フィードバック=обратная связь、更新履歴=журнал изменений
  （リリースノートは сводка изменений）、音質=качество звука、
  テーマ=тема、同期=синхронизация、ムード=настроение（表示ラベルは
  Релакс・Фокус 等の具体名）、ジャンル=жанр、いいね=нравится
  （解除は Убрать отметку «Нравится»）、登録（アーティスト）=
  подписаться（登録済みは Вы подписаны、解除は отписаться）、
  クレジット=сведения об авторах、単語同期=синхронизация по словам
  （行同期は синхронизация по строкам、単語・音節同期は
  синхронизация по словам/слогам）、まとまり／コレクション=коллекция、
  投票の高評価／低評価=положительная оценка／отрицательная оценка
  （スコアは оценка）、ミックス／ラジオ=радио（開始失敗は
  Не удалось запустить микс とする）、連携=подключение
  （連携済みは подключён／подключено）、早期アクセス=ранний доступ、
  履歴=история、公開設定（フィールド名）=конфиденциальность、
  非公開（プレイリスト）=частный（плейлист に性数一致。限定公開=
  доступ по ссылке、公開=открытый）、ログイン情報=данные для входа、
  この曲=эта песня、アイコン=значок、動画=видео、端末=устройство、
  画面=экран、シャッフル=перемешивание（動作ラベルは Перемешать）、
  リピート=повтор。
- 複数形は one / few / many / other の4カテゴリを全て書く
  （one は1・21・31等、few は2〜4・22〜24等、many は0・5〜20・25〜30等、
  other は小数。名詞の形はカテゴリと格で変える。例: {count} песня／
  песни／песен／песни、{count} минута／минуты／минут／минуты、
  {count} настройка／настройки／настроек／настройки。
  「〜まで」の属格や目的格では形が変わる（до {count} песни／песен、
  Применить {count} настройку／настройки／настроек）。
  動詞・形容詞の性数一致もカテゴリで変える（Осталась {minutes} минута／
  Осталось {minutes} минуты／минут、Импортирована {count} настройка／
  Импортировано {count} настройки／настроек）。件数は全カテゴリで
  数値を表示する。
- 数字・日付・パーセントはロケール整形に従う
  （パーセントは「100 %」と空白を入れる）。再生時間の mm:ss は
  ラテン数字・LTR固定（「数字・表記の決め」参照）。容量（МБ・ГБ・КБ）・
  ビットレート（кбит/с）はロシア語表記とし、バージョン・鍵ID・
  倍率（1.0x等）のリテラル表記はラテン文字・数字のまま置く。
- 句読点はロシア語の慣習に従い、疑問符・コロンの前に空白は
  入れない（URL・時刻・識別子の中のコロンも同様）。引用は « » を
  使う。スラッシュは前後に空白を入れる（URL・識別子・
  словам/слогам のような複合表記は例外）。進行中表示は原文どおり
  「...」または「…」を保持する。性数一致は名詞の性に合わせる
  （плейлист は男性形で частный／открытый、песня は女性形、
  библиотека・коллекция は女性形等）。アーティスト等の性が定まらない
  対象や、まとまり名のように性が定まらないプレースホルダは、
  性別を決めつけない言い回しにする（«{title}» закреплено／сохранено
  等の中性形・名詞形）。beta 表記は「бета」とロシア語で書く。
  狭幅対策としてライブラリの並び替えラベル librarySortRecent は
  短い Недавние とする。
- 通読レビュー（全646キー、ネイティブ確認なし）反映: 次の曲／
  前の曲は Следующая песня／Предыдущая песня（タブ名 Далее は維持）、
  次に再生は Воспроизвести далее、固定解除は
  Убрать из быстрого доступа、歌詞の一致度は
  Степень совпадения、ライセンス節は Лицензии и авторство とする。
  スマートダウンロード経由は Скачано через умные загрузки、
  最近再生した曲は Недавно прослушано、ライブラリへ保存は
  Добавить в библиотеку（完了通知は «{title}» добавлено 〜）とする。
  連携ボタンは Подключить аккаунт で手順文の引用も揃え、上級者向けは
  Для опытных пользователей: 〜 とする。形式・値が不正な場合は
  недействительный 系ではなく некорректный 系とし、主語の性数に
  合わせる（некорректен／некорректна／некорректно／некорректное）。
  再生可能な曲なしは доступных для воспроизведения の形にする。
  一般カテゴリは Общие настройки、紫は Фиолет、検索カテゴリは
  Хит-парад・Зарубежная поп-музыка・Чилл / Релакс とする。
  最終更新の未更新表示は「Обновлено: {lastRefreshed}」の文脈で
  Ещё не обновлялось と重なるため Никогда を維持する。

### uk（ウクライナ語）

- 文体: 地域を特定しない標準ウクライナ語に固定し、二人称は ви に固定する
  （ти は使わない。依頼・案内は Вставте〜、Увійдіть〜、Введіть〜等の
  ви の命令形、所有は ваш／ваша／ваше／ваші）。ロシア語語彙・
  ロシア語綴りの混入（суржик）を避け、ウクライナ語固有文字
  （і、ї、є、ґ）と正書法に従う（例: налаштування、черга、
  завантаження、обліковий запис、зворотний зв’язок）。
  説明文・通知・エラー文・確認文は簡潔な文にし、破壊的操作は
  「Цю дію не можна скасувати」等で結果を明示する。短いラベルは
  設定項目名・セクション名を名詞句（Налаштування тексту пісні、
  Швидкість відтворення、Резервна копія налаштувань等）、
  ボタン・メニュー項目を不定形（Закрити、Скасувати、Зберегти、
  Видалити、Додати до черги等）で揃え、状態表示は形容詞・名詞句に
  する。感嘆符は使わない。ラベルは文頭大文字（sentence case）とし、
  固有名詞以外は単語ごとに大文字化しない。引用は « » を使う。
  区切りは「 · 」とする。
- 核用語の定訳: 歌詞=текст пісні（カテゴリ名は Текст пісні、タブ名は
  短く Текст）、対訳=переклад тексту пісні（歌詞付属の翻訳行。
  自動翻訳は машинний переклад、内蔵対訳は вбудований переклад）、
  ローマ字=романізація、読み仮名=читання、音訳=транслітерація、
  キュー=черга（再生キューは черга відтворення、
  キューを閉じるは意味に寄せて Очистити чергу）、
  プレイリスト=плейлист（複数は плейлисти）、アルバム=альбом、
  ライブラリ=бібліотека、ダウンロード=завантаження（名詞。複数は
  завантаження、動詞は завантажити、ダウンロード済みは
  завантажений／завантажена／завантажені）、オフライン=офлайн
  （オフラインダウンロードは офлайн-завантаження）、
  スマートダウンロード=розумні завантаження、
  提供元=джерело（歌詞提供元は джерело тексту пісні）、
  投票=голосування（動詞は голосувати、1票は голос）、
  再生速度=швидкість відтворення、
  省電力モード=режим енергоощадження、曲=пісня（複数は пісні、
  трек は技術的な文脈と「この曲」の言い換えのみ）、
  アーティスト=виконавець、スリープタイマー=таймер сну、
  キャッシュ=кеш、バックアップ=резервна копія（エクスポートは
  експортувати、インポートは імпортувати）、ログイン=увійти
  （名詞は вхід）、ログアウト=вийти з облікового запису、
  検索=пошук（動詞・ボタンは знайти）、設定=налаштування
  （個別の設定項目も налаштування）、アカウント=обліковий запис、
  フィードバック=зворотний зв’язок、更新履歴=журнал змін
  （リリースノートは зведення змін）、音質=якість звуку、
  テーマ=тема、同期=синхронізація、ムード=настрій（表示ラベルは
  Релакс・Фокус 等の具体名）、ジャンル=жанр、いいね=подобається
  （解除は Прибрати позначку «Подобається»）、登録（アーティスト）=
  підписатися（登録済みは Ви підписані、解除は відписатися）、
  クレジット=відомості про авторів、単語同期=синхронізація за словами
  （行同期は синхронізація за рядками、単語・音節同期は
  синхронізація за словами/складами）、まとまり／コレクション=колекція、
  投票の高評価／低評価=позитивна оцінка／негативна оцінка
  （スコアは оцінка）、ミックス／ラジオ=радіо（開始失敗は
  Не вдалося запустити мікс とする）、連携=підключення
  （連携済みは підключено）、早期アクセス=ранній доступ、
  履歴=історія、公開設定（フィールド名）=конфіденційність、
  非公開（プレイリスト）=приватний（плейлист に性数一致。限定公開=
  доступ за посиланням、公開=відкритий）、ログイン情報=дані для входу、
  この曲=ця пісня、アイコン=піктограма、動画=відео、端末=пристрій、
  画面=екран、シャッフル=перемішування（動作ラベルは Перемішати）、
  リピート=повтор。
- 複数形は one / few / many / other の4カテゴリを全て書く
  （one は1・21・31等、few は2〜4・22〜24等、many は0・5〜20・25〜30等、
  other は小数。名詞の形はカテゴリと格で変える。例: {count} пісня／
  пісні／пісень／пісні、{count} хвилина／хвилини／хвилин／хвилини、
  {count} налаштування／налаштування／налаштувань／налаштування。
  「〜まで」の属格や目的格では形が変わる（до {count} пісні／пісень、
  Застосувати {count} налаштування／налаштувань）。
  動詞・形容詞の性数一致もカテゴリで変える（Залишилася {minutes}
  хвилина／Залишилося {minutes} хвилини／хвилин、Імпортовано
  {count} налаштування／налаштувань）。件数は全カテゴリで
  数値を表示する。
- 数字・日付・パーセントはロケール整形に従う
  （パーセントは「100 %」と空白を入れる）。再生時間の mm:ss は
  ラテン数字・LTR固定（「数字・表記の決め」参照）。容量（МБ・ГБ・КБ）・
  ビットレート（кбіт/с）はウクライナ語表記とし、バージョン・鍵ID・
  倍率（1.0x等）のリテラル表記はラテン文字・数字のまま置く。
- 句読点はウクライナ語の慣習に従い、疑問符・コロンの前に空白は
  入れない（URL・時刻・識別子の中のコロンも同様）。引用は « » を
  使う。スラッシュは前後に空白を入れる（URL・識別子・
  словами/складами のような複合表記は例外）。進行中表示は原文どおり
  「...」または「…」を保持する。性数一致は名詞の性に合わせる
  （плейлист は男性形で приватний／відкритий、пісня は女性形、
  бібліотека・колекція は女性形等）。アーティスト等の性が定まらない
  対象や、まとまり名のように性が定まらないプレースホルダは、
  性別を決めつけない言い回しにする（«{title}» закріплено／додано
  等の中性形・名詞形）。beta 表記は「бета」とウクライナ語で書く。
  狭幅対策としてライブラリの並び替えラベル librarySortRecent は
  短い Нещодавні とする。形式・値が不正な場合は некоректний 系とし、
  主語の性数に合わせる（некоректний／некоректна／некоректне）。
  最終更新の未更新表示は「Оновлено: {lastRefreshed}」の文脈で
  重ならないよう Ніколи とする。

- 通読レビュー（全646キー、ネイティブ確認なし）反映: 次に再生は
  Відтворити наступною、一時停止ボタンは Призупинити（名詞 Пауза と
  区別）、検索カテゴリは Хіт-парад・Чил / релакс、編集は
  Редагувати 系に統一する（collectionReorder の Змінити порядок は
  維持）。確認ダイアログ本文は不定形の命令形ではなく陳述形
  （〜буде відключено／видалено、Цю дію не можна скасувати）で書く。
  件数の上限表示 collectionTrackCountMore は全複数形カテゴリで
  {count}+ пісень に統一する。フレーム時間オーバーレイは
  Оверлей часу кадру、試行済み提供元は Перевірені джерела、
  ejs ライセンス文は Для обчислення підписів〜とする。鍵は
  приватний ключ／публічний ключ（закритий／відкритий ключ は
  使わない）、Cookie は大文字表記に統一する（見出し・ボタン・
  手順文の引用も揃える）。連携ボタンは
  Підключити обліковий запис YouTube Music と正式名まで書き、
  手順文の引用も一致させる。ログイン情報は дані для входу、
  起動時ページは Стартова сторінка（バックアップ検証の
  スタートアップタブは Стартова вкладка）、Identity JSON は
  原文表記のまま置く。Android のランチャーは лаунчер、
  発熱時の自動省電力は Автоматичне енергоощадження під час
  нагрівання、サンプル提供元は Локальний зразок、再検索は
  Шукати текст пісні знову、詳細は Детальніше、関連タブは Схожі、
  プレイリストへ追加は Додати до плейлиста、表示切替は
  Перейти до списку／Перейти до сітки とする。正書法の
  і／й・у／в・та の使い分け（Скло й текст пісні、
  в звичайній якості、програвач та екран、ПК, і після входу〜）と
  区切り「 · 」（libraryGroupSubtitle 系の • も · に統一）を守る。

## 定訳スポットチェック表（機械可読）

テスト（test/l10n/arb_consistency_test.dart）がこの表を読み、
対象キーの値に定訳が含まれることを照合する。言語追加時は、
その言語の核用語の行を翻訳と同じ変更で追加する。
表の直前のマーカー行は消さないこと。

<!-- spot-check-table -->
| キー | ロケール | 含まれるべき定訳 |
| --- | --- | --- |
| settingsCatLyrics | ja | 歌詞 |
| settingsCatLyrics | en | Lyrics |
| playerLyricsTranslation | ja | 対訳 |
| playerLyricsTranslation | en | Translation |
| settingsLyricsSubtextSection | ja | ローマ字 |
| settingsLyricsSubtextSection | en | Romanization |
| menuAddToQueue | ja | キュー |
| menuAddToQueue | en | queue |
| searchFilterPlaylists | ja | プレイリスト |
| searchFilterPlaylists | en | Playlists |
| navLibrary | ja | ライブラリ |
| navLibrary | en | Library |
| commonDownload | ja | ダウンロード |
| commonDownload | en | Download |
| settingsOfflineDownloadsSection | ja | オフライン |
| settingsOfflineDownloadsSection | en | Offline |
| menuProviderSelection | ja | 提供元 |
| menuProviderSelection | en | provider |
| playerLyricsVoteUnavailable | ja | 投票 |
| playerLyricsVoteUnavailable | en | Voting |
| settingsPlaybackSpeedTitle | ja | 再生速度 |
| settingsPlaybackSpeedTitle | en | Playback speed |
| settingsLowPowerTitle | ja | 省電力 |
| settingsLowPowerTitle | en | Low power |
| menuSleepTimer | ja | スリープタイマー |
| menuSleepTimer | en | Sleep timer |
| settingsBackupSection | ja | バックアップ |
| settingsBackupSection | en | backup |
| accountSignOut | ja | ログアウト |
| accountSignOut | en | Sign out |
| navSearch | ja | 検索 |
| navSearch | en | Search |
| settingsTitle | ja | 設定 |
| settingsTitle | en | Settings |
| accountTitle | ja | アカウント |
| accountTitle | en | Account |
| settingsCatLyrics | ko | 가사 |
| playerLyricsTranslation | ko | 가사 번역 |
| settingsLyricsSubtextSection | ko | 로마자 |
| menuAddToQueue | ko | 대기열 |
| searchFilterPlaylists | ko | 재생목록 |
| navLibrary | ko | 라이브러리 |
| commonDownload | ko | 다운로드 |
| settingsOfflineDownloadsSection | ko | 오프라인 |
| menuProviderSelection | ko | 제공처 |
| playerLyricsVoteUnavailable | ko | 투표 |
| settingsPlaybackSpeedTitle | ko | 재생 속도 |
| settingsLowPowerTitle | ko | 절전 |
| menuSleepTimer | ko | 취침 타이머 |
| settingsBackupSection | ko | 백업 |
| accountSignOut | ko | 로그아웃 |
| navSearch | ko | 검색 |
| settingsTitle | ko | 설정 |
| accountTitle | ko | 계정 |
| lyricsProviderDescUnison | ko | 단어 단위 동기화 |
| playerLyricsVoteUp | ko | 추천 |
| playerLyricsVoteDown | ko | 비추천 |
| menuDeleteDownloadedCollectionMessage | ko | 컬렉션 |
| settingsCatLyrics | zh | 歌词 |
| playerLyricsTranslation | zh | 歌词翻译 |
| settingsLyricsSubtextSection | zh | 罗马字 |
| menuAddToQueue | zh | 队列 |
| searchFilterPlaylists | zh | 播放列表 |
| navLibrary | zh | 音乐库 |
| commonDownload | zh | 下载 |
| settingsOfflineDownloadsSection | zh | 离线 |
| menuProviderSelection | zh | 提供方 |
| playerLyricsVoteUnavailable | zh | 投票 |
| settingsPlaybackSpeedTitle | zh | 播放速度 |
| settingsLowPowerTitle | zh | 省电 |
| menuSleepTimer | zh | 睡眠定时器 |
| settingsBackupSection | zh | 备份 |
| accountSignOut | zh | 退出登录 |
| navSearch | zh | 搜索 |
| settingsTitle | zh | 设置 |
| accountTitle | zh | 账号 |
| lyricsProviderDescUnison | zh | 单词同步 |
| playerLyricsVoteUp | zh | 好评 |
| playerLyricsVoteDown | zh | 差评 |
| menuDeleteDownloadedCollectionMessage | zh | 合集 |
| settingsUpdateEarly | zh | 抢先版 |
| libraryHistoryTitle | zh | 历史记录 |
| playlistPrivacyPrivate | zh | 私人 |
| settingsCatLyrics | zh_Hant | 歌詞 |
| playerLyricsTranslation | zh_Hant | 歌詞翻譯 |
| settingsLyricsSubtextSection | zh_Hant | 羅馬字 |
| menuAddToQueue | zh_Hant | 佇列 |
| searchFilterPlaylists | zh_Hant | 播放清單 |
| navLibrary | zh_Hant | 音樂庫 |
| commonDownload | zh_Hant | 下載 |
| settingsOfflineDownloadsSection | zh_Hant | 離線 |
| menuProviderSelection | zh_Hant | 提供者 |
| playerLyricsVoteUnavailable | zh_Hant | 投票 |
| settingsPlaybackSpeedTitle | zh_Hant | 播放速度 |
| settingsLowPowerTitle | zh_Hant | 省電 |
| menuSleepTimer | zh_Hant | 睡眠計時器 |
| settingsBackupSection | zh_Hant | 備份 |
| accountSignOut | zh_Hant | 登出 |
| navSearch | zh_Hant | 搜尋 |
| settingsTitle | zh_Hant | 設定 |
| accountTitle | zh_Hant | 帳號 |
| lyricsProviderDescUnison | zh_Hant | 逐字同步 |
| playerLyricsVoteUp | zh_Hant | 正評 |
| playerLyricsVoteDown | zh_Hant | 負評 |
| menuDeleteDownloadedCollectionMessage | zh_Hant | 合輯 |
| settingsUpdateEarly | zh_Hant | 搶先版 |
| libraryHistoryTitle | zh_Hant | 歷史紀錄 |
| playlistPrivacyPrivate | zh_Hant | 私人 |
| settingsCatLyrics | ar | كلمات الأغنية |
| playerLyricsTranslation | ar | ترجمة كلمات الأغنية |
| settingsLyricsSubtextSection | ar | النقحرة اللاتينية |
| menuAddToQueue | ar | قائمة الانتظار |
| searchFilterPlaylists | ar | قوائم التشغيل |
| navLibrary | ar | المكتبة |
| commonDownload | ar | تنزيل |
| settingsOfflineDownloadsSection | ar | دون اتصال |
| menuProviderSelection | ar | مزوّد |
| playerLyricsVoteUnavailable | ar | التصويت |
| settingsPlaybackSpeedTitle | ar | سرعة التشغيل |
| settingsLowPowerTitle | ar | توفير الطاقة |
| menuSleepTimer | ar | مؤقّت النوم |
| settingsBackupSection | ar | النسخة الاحتياطية |
| accountSignOut | ar | تسجيل الخروج |
| navSearch | ar | بحث |
| settingsTitle | ar | الإعدادات |
| accountTitle | ar | الحساب |
| lyricsProviderDescUnison | ar | مزامنة على مستوى الكلمة |
| playerLyricsVoteUp | ar | تصويت إيجابي |
| playerLyricsVoteDown | ar | تصويت سلبي |
| menuDeleteDownloadedCollectionMessage | ar | المجموعات |
| settingsUpdateEarly | ar | الوصول المبكر |
| libraryHistoryTitle | ar | السجل |
| playlistPrivacyPrivate | ar | خاصة |
| settingsCatLyrics | es | Letra |
| playerLyricsTranslation | es | Traducción de la letra |
| settingsLyricsSubtextSection | es | romanización |
| menuAddToQueue | es | cola |
| searchFilterPlaylists | es | Listas de reproducción |
| navLibrary | es | Biblioteca |
| commonDownload | es | Descargar |
| settingsOfflineDownloadsSection | es | sin conexión |
| menuProviderSelection | es | Proveedor |
| playerLyricsVoteUnavailable | es | votación |
| settingsPlaybackSpeedTitle | es | Velocidad de reproducción |
| settingsLowPowerTitle | es | ahorro de energía |
| menuSleepTimer | es | Temporizador de apagado |
| settingsBackupSection | es | Copia de seguridad |
| accountSignOut | es | Cerrar sesión |
| navSearch | es | Buscar |
| settingsTitle | es | Configuración |
| accountTitle | es | Cuenta |
| lyricsProviderDescUnison | es | Sincronización palabra por palabra |
| playerLyricsVoteUp | es | Voto positivo |
| playerLyricsVoteDown | es | Voto negativo |
| menuDeleteDownloadedCollectionMessage | es | colecciones |
| settingsUpdateEarly | es | Acceso anticipado |
| libraryHistoryTitle | es | Historial |
| playlistPrivacyPrivate | es | Privada |
| settingsCatLyrics | pt | Letra |
| playerLyricsTranslation | pt | Tradução da letra |
| settingsLyricsSubtextSection | pt | romanização |
| menuAddToQueue | pt | fila |
| searchFilterPlaylists | pt | Listas de reprodução |
| navLibrary | pt | Biblioteca |
| commonDownload | pt | Baixar |
| settingsOfflineDownloadsSection | pt | offline |
| menuProviderSelection | pt | Provedor |
| playerLyricsVoteUnavailable | pt | votação |
| settingsPlaybackSpeedTitle | pt | Velocidade de reprodução |
| settingsLowPowerTitle | pt | economia de energia |
| menuSleepTimer | pt | Temporizador de sono |
| settingsBackupSection | pt | Backup |
| accountSignOut | pt | Sair |
| navSearch | pt | Buscar |
| settingsTitle | pt | Configurações |
| accountTitle | pt | Conta |
| lyricsProviderDescUnison | pt | Sincronização palavra por palavra |
| playerLyricsVoteUp | pt | Votar positivo |
| playerLyricsVoteDown | pt | Votar negativo |
| menuDeleteDownloadedCollectionMessage | pt | coleções |
| settingsUpdateEarly | pt | Acesso antecipado |
| libraryHistoryTitle | pt | Histórico |
| playlistPrivacyPrivate | pt | Privada |
| settingsCatLyrics | fr | Paroles |
| playerLyricsTranslation | fr | Traduction des paroles |
| settingsLyricsSubtextSection | fr | romanisation |
| menuAddToQueue | fr | file d’attente |
| searchFilterPlaylists | fr | Listes de lecture |
| navLibrary | fr | Bibliothèque |
| commonDownload | fr | Télécharger |
| settingsOfflineDownloadsSection | fr | hors ligne |
| menuProviderSelection | fr | Fournisseur |
| playerLyricsVoteUnavailable | fr | vote |
| settingsPlaybackSpeedTitle | fr | Vitesse de lecture |
| settingsLowPowerTitle | fr | économie d’énergie |
| menuSleepTimer | fr | Minuteur de veille |
| settingsBackupSection | fr | Sauvegarde |
| accountSignOut | fr | Se déconnecter |
| navSearch | fr | Rechercher |
| settingsTitle | fr | Paramètres |
| accountTitle | fr | Compte |
| lyricsProviderDescUnison | fr | Synchronisation mot à mot |
| playerLyricsVoteUp | fr | vote positif |
| playerLyricsVoteDown | fr | vote négatif |
| menuDeleteDownloadedCollectionMessage | fr | collections |
| settingsUpdateEarly | fr | Accès anticipé |
| libraryHistoryTitle | fr | Historique |
| playlistPrivacyPrivate | fr | Privée |
| settingsCatFeedback | fr | Retours |
| settingsCatLyrics | de | Songtext |
| playerLyricsTranslation | de | Übersetzung |
| settingsLyricsSubtextSection | de | Romanisierung |
| menuAddToQueue | de | Warteschlange |
| searchFilterPlaylists | de | Wiedergabelisten |
| navLibrary | de | Bibliothek |
| commonDownload | de | Herunterladen |
| settingsOfflineDownloadsSection | de | Offline |
| menuProviderSelection | de | Anbieter |
| playerLyricsVoteUnavailable | de | Abstimmen |
| settingsPlaybackSpeedTitle | de | Wiedergabegeschwindigkeit |
| settingsLowPowerTitle | de | Energiesparmodus |
| menuSleepTimer | de | Sleep-Timer |
| settingsBackupSection | de | Sicherung |
| accountSignOut | de | Abmelden |
| navSearch | de | Suche |
| settingsTitle | de | Einstellungen |
| accountTitle | de | Konto |
| lyricsProviderDescUnison | de | Wortgenau synchronisiert |
| playerLyricsVoteUp | de | positiv |
| playerLyricsVoteDown | de | negativ |
| menuDeleteDownloadedCollectionMessage | de | Sammlungen |
| settingsUpdateEarly | de | Vorabzugang |
| libraryHistoryTitle | de | Verlauf |
| playlistPrivacyPrivate | de | Privat |
| settingsCatFeedback | de | Feedback |
| settingsCatLyrics | it | Testi |
| playerLyricsTranslation | it | Traduzione dei testi |
| settingsLyricsSubtextSection | it | romanizzazione |
| menuAddToQueue | it | coda |
| searchFilterPlaylists | it | Playlist |
| navLibrary | it | Libreria |
| commonDownload | it | Scarica |
| settingsOfflineDownloadsSection | it | offline |
| menuProviderSelection | it | Fornitore |
| playerLyricsVoteUnavailable | it | votazione |
| settingsPlaybackSpeedTitle | it | Velocità di riproduzione |
| settingsLowPowerTitle | it | risparmio energetico |
| menuSleepTimer | it | Timer di spegnimento |
| settingsBackupSection | it | Backup |
| accountSignOut | it | Esci dall’account |
| navSearch | it | Cerca |
| settingsTitle | it | Impostazioni |
| accountTitle | it | Account |
| lyricsProviderDescUnison | it | Sincronizzazione parola per parola |
| playerLyricsVoteUp | it | voto positivo |
| playerLyricsVoteDown | it | voto negativo |
| menuDeleteDownloadedCollectionMessage | it | raccolte |
| settingsUpdateEarly | it | Accesso anticipato |
| libraryHistoryTitle | it | Cronologia |
| playlistPrivacyPrivate | it | Privata |
| settingsCatFeedback | it | Feedback |
| settingsCatLyrics | ru | Текст песни |
| playerLyricsTranslation | ru | Перевод текста песни |
| settingsLyricsSubtextSection | ru | романизация |
| menuAddToQueue | ru | очередь |
| searchFilterPlaylists | ru | Плейлисты |
| navLibrary | ru | Библиотека |
| commonDownload | ru | Скачать |
| settingsOfflineDownloadsSection | ru | Офлайн |
| menuProviderSelection | ru | Источник |
| playerLyricsVoteUnavailable | ru | Голосование |
| settingsPlaybackSpeedTitle | ru | Скорость воспроизведения |
| settingsLowPowerTitle | ru | энергосбережения |
| menuSleepTimer | ru | Таймер сна |
| settingsBackupSection | ru | Резервная копия |
| accountSignOut | ru | Выйти из аккаунта |
| navSearch | ru | Поиск |
| settingsTitle | ru | Настройки |
| accountTitle | ru | Аккаунт |
| lyricsProviderDescUnison | ru | Синхронизация по словам |
| playerLyricsVoteUp | ru | Положительная оценка |
| playerLyricsVoteDown | ru | Отрицательная оценка |
| menuDeleteDownloadedCollectionMessage | ru | коллекций |
| settingsUpdateEarly | ru | Ранний доступ |
| libraryHistoryTitle | ru | История |
| playlistPrivacyPrivate | ru | Частный |
| settingsCatFeedback | ru | Обратная связь |
| settingsCatLyrics | uk | Текст пісні |
| playerLyricsTranslation | uk | Переклад тексту пісні |
| settingsLyricsSubtextSection | uk | романізація |
| menuAddToQueue | uk | черги |
| searchFilterPlaylists | uk | Плейлисти |
| navLibrary | uk | Бібліотека |
| commonDownload | uk | Завантажити |
| settingsOfflineDownloadsSection | uk | Офлайн |
| menuProviderSelection | uk | Джерело |
| playerLyricsVoteUnavailable | uk | Голосування |
| settingsPlaybackSpeedTitle | uk | Швидкість відтворення |
| settingsLowPowerTitle | uk | енергоощадження |
| menuSleepTimer | uk | Таймер сну |
| settingsBackupSection | uk | Резервна копія |
| accountSignOut | uk | Вийти з облікового запису |
| navSearch | uk | Пошук |
| settingsTitle | uk | Налаштування |
| accountTitle | uk | Обліковий запис |
| lyricsProviderDescUnison | uk | Синхронізація за словами |
| playerLyricsVoteUp | uk | Позитивна оцінка |
| playerLyricsVoteDown | uk | Негативна оцінка |
| menuDeleteDownloadedCollectionMessage | uk | колекцій |
| settingsUpdateEarly | uk | Ранній доступ |
| libraryHistoryTitle | uk | Історія |
| playlistPrivacyPrivate | uk | Приватний |
| settingsCatFeedback | uk | Зворотний зв’язок |
