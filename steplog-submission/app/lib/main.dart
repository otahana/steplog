import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'dart:math' as math;

// ============================================================
// 色（デザイン案に合わせたコーラルピンク）
// ============================================================
const Color kPrimary = Color(0xFFEE5F63);
const Color kBg = Color(0xFFFFF4F4); // トーク画面の背景
const Color kBgGray = Color(0xFFF6F6F6); // そのほかの画面の背景
const Color kBgHome = Color(0xFFFCFCFC); // ホーム・実績（バッジ）の背景
const Color kDone = Color(0xFF4CB0CC); // 「できた」の水色
const Color kPinkLight = Color(0xFFFFE3E3);
const Color kPinkMid = Color(0xFFF7C4C4);
const Color kText = Color(0xFF3B3B3B);
const Color kShadow = Color(0x1F000000);

InputBorder pillBorder(double radius) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(radius),
      borderSide: const BorderSide(color: kPrimary, width: 1.5),
    );

// ============================================================
// 日付まわりの小さな道具
// ============================================================
DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

String isoDate(DateTime d) {
  final m = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return '${d.year.toString().padLeft(4, '0')}-$m-$day';
}

String fullDate(DateTime d) => '${d.year}年${d.month}月${d.day}日';

String stepDateText(Map<String, dynamic> s) {
  final a = DateTime.tryParse((s['start'] ?? '').toString());
  final b = DateTime.tryParse((s['end'] ?? '').toString());
  if (a == null || b == null) return '';
  final x = '${a.month}/${a.day}';
  final y = '${b.month}/${b.day}';
  return x == y ? x : '$x〜$y';
}

// ============================================================
// 目標のデータと、保存
// ============================================================
List<Map<String, dynamic>> _toMapList(dynamic raw) {
  if (raw is! List) return [];
  return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
}

class Goal {
  final String id;
  String title;
  DateTime? deadline;
  String note;
  List<Map<String, dynamic>> messages;
  // 相談モードの会話（計画づくりの会話とは、別に保存する）
  List<Map<String, dynamic>> consultMessages;
  // 各ステップ: title / status(未達成・達成・できなかった) / start / end / memo / recordedAt
  List<Map<String, dynamic>> steps;
  bool confirmed;
  DateTime createdAt;

  Goal({
    required this.id,
    required this.title,
    this.deadline,
    this.note = '',
    List<Map<String, dynamic>>? messages,
    List<Map<String, dynamic>>? consultMessages,
    List<Map<String, dynamic>>? steps,
    this.confirmed = false,
    DateTime? createdAt,
  })  : messages = messages ?? [],
        consultMessages = consultMessages ?? [],
        steps = steps ?? [],
        createdAt = createdAt ?? DateTime.now();

  int get doneCount => steps.where((s) => s['status'] == '達成').length;

  double get progress => steps.isEmpty ? 0 : doneCount / steps.length;

  bool get isCompleted =>
      confirmed && steps.isNotEmpty && doneCount == steps.length;

  bool get isStarted => confirmed && steps.isNotEmpty;

  // 達成した目標の、作ってから達成までの日数
  int? get daysTaken {
    if (!isCompleted) return null;
    DateTime? last;
    for (final st in steps) {
      final d = DateTime.tryParse((st['recordedAt'] ?? '').toString());
      if (d != null && (last == null || d.isAfter(last))) last = d;
    }
    if (last == null) return null;
    return dateOnly(last).difference(dateOnly(createdAt)).inDays + 1;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'deadline': deadline?.toIso8601String(),
        'note': note,
        'messages': messages,
        'consultMessages': consultMessages,
        'steps': steps,
        'confirmed': confirmed,
        'createdAt': createdAt.toIso8601String(),
      };

  factory Goal.fromJson(Map<String, dynamic> j) => Goal(
        id: (j['id'] ?? '').toString(),
        title: (j['title'] ?? '').toString(),
        deadline: j['deadline'] == null
            ? null
            : DateTime.tryParse(j['deadline'].toString()),
        note: (j['note'] ?? '').toString(),
        messages: _toMapList(j['messages']),
        consultMessages: _toMapList(j['consultMessages']),
        steps: _toMapList(j['steps']),
        confirmed: j['confirmed'] == true,
        createdAt: DateTime.tryParse((j['createdAt'] ?? '').toString()),
      );
}

class GoalRepo {
  static const String _key = 'steplog_goals_v1';
  static const String _currentKey = 'steplog_current_goal_v1';
  static String? currentId;
  static final List<Goal> goals = [];
  // 保存のたびに数字が増える。画面はこれを見て自動で表示を更新する
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      currentId = prefs.getString(_currentKey);
      goals.clear();
      if (raw == null) return;
      final list = jsonDecode(raw) as List;
      for (final e in list) {
        goals.add(Goal.fromJson(Map<String, dynamic>.from(e as Map)));
      }
    } catch (_) {
      goals.clear();
    }
  }

  static Future<void> save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _key, jsonEncode(goals.map((g) => g.toJson()).toList()));
    } catch (_) {
      // 保存に失敗しても、アプリは止めない
    }
    revision.value++;
  }

  static Future<void> setCurrent(String id) async {
    currentId = id;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_currentKey, id);
    } catch (_) {
      // 保存に失敗しても、アプリは止めない
    }
    revision.value++;
  }

  static Future<void> add(Goal g) async {
    goals.insert(0, g);
    await save();
  }

  static Future<void> remove(Goal g) async {
    goals.removeWhere((x) => x.id == g.id);
    await save();
  }

  static Future<void> clearAll() async {
    goals.clear();
    await save();
  }
}

// ============================================================
// ペルソナ（ユーザーのプロフィール）と、保存
// ============================================================
class Persona {
  String nickname;
  String status; // 学生・社会人・その他
  List<String> traits; // 性格・傾向
  String tone; // AIの話し方
  String about; // 自由記入
  String aiName; // AIの名前
  String age; // 年齢
  String traitNote; // 性格の補足（自由記入）
  String toneNote; // 話し方の補足（自由記入）

  Persona({
    this.nickname = '',
    this.status = '',
    List<String>? traits,
    this.tone = '',
    this.about = '',
    this.aiName = 'ミチ',
    this.age = '',
    this.traitNote = '',
    this.toneNote = '',
  }) : traits = traits ?? [];

  Map<String, dynamic> toJson() => {
        'nickname': nickname,
        'status': status,
        'traits': traits,
        'tone': tone,
        'about': about,
        'aiName': aiName,
        'age': age,
        'traitNote': traitNote,
        'toneNote': toneNote,
      };

  factory Persona.fromJson(Map<String, dynamic> j) => Persona(
        nickname: (j['nickname'] ?? '').toString(),
        status: (j['status'] ?? '').toString(),
        traits: j['traits'] is List
            ? (j['traits'] as List).map((e) => e.toString()).toList()
            : [],
        tone: (j['tone'] ?? '').toString(),
        about: (j['about'] ?? '').toString(),
        aiName: (j['aiName'] ?? '').toString().trim().isEmpty
            ? 'ミチ'
            : j['aiName'].toString().trim(),
        age: (j['age'] ?? '').toString(),
        traitNote: (j['traitNote'] ?? '').toString(),
        toneNote: (j['toneNote'] ?? '').toString(),
      );
}

class PersonaRepo {
  static const String _key = 'steplog_persona_v1';
  static Persona persona = Persona();

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return;
      persona = Persona.fromJson(
          Map<String, dynamic>.from(jsonDecode(raw) as Map));
    } catch (_) {
      persona = Persona();
    }
  }

  static Future<void> save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(persona.toJson()));
    } catch (_) {
      // 保存に失敗しても、アプリは止めない
    }
  }

  // サーバー（AI）に渡す形
  static Map<String, dynamic> toServerJson() => persona.toJson();
}

// steplogのロゴ（assets/images/steplog_logo.png）。画像がまだないときは、文字で代わりに表示する
class LogoImage extends StatelessWidget {
  final double height;
  // true = オレンジの帯の上で使う。白いロゴ画像（steplog_logo_white.png）があればそれを、
  // なければ、ふつうのロゴを白く塗って表示する
  final bool white;
  const LogoImage({super.key, required this.height, this.white = false});

  Widget _fallback() {
    return Text(
      'steplog',
      style: TextStyle(
        fontSize: height * 0.9,
        fontWeight: FontWeight.w900,
        color: white ? Colors.white : kPrimary,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const normal = 'assets/images/steplog_logo.png';
    const whiteFile = 'assets/images/steplog_logo_white.png';
    if (!white) {
      return Image.asset(
        normal,
        height: height,
        fit: BoxFit.contain,
        errorBuilder: (c, e, st) => _fallback(),
      );
    }
    return Image.asset(
      whiteFile,
      height: height,
      fit: BoxFit.contain,
      errorBuilder: (c, e, st) => Image.asset(
        normal,
        height: height,
        fit: BoxFit.contain,
        color: Colors.white,
        colorBlendMode: BlendMode.srcIn,
        errorBuilder: (c2, e2, st2) => _fallback(),
      ),
    );
  }
}

// 全角の数字（２０）も、半角の数字（20）も、同じように扱う（保存は半角）
String toHalfWidthDigits(String s, {int maxLength = 3}) {
  final buf = StringBuffer();
  for (final r in s.runes) {
    if (r >= 0x30 && r <= 0x39) {
      buf.writeCharCode(r);
    } else if (r >= 0xFF10 && r <= 0xFF19) {
      buf.writeCharCode(r - 0xFF10 + 0x30);
    }
    if (buf.length >= maxLength) break;
  }
  return buf.toString();
}

// ============================================================
// 接続先・AIの名前
// ============================================================
// 開いているページと同じ場所のサーバーにつなぐ（パソコンでもスマホでも動く）
String get apiBase {
  final host = Uri.base.host;
  return 'http://${host.isEmpty ? '127.0.0.1' : host}:3000';
}

String get aiName {
  final n = PersonaRepo.persona.aiName.trim();
  return n.isEmpty ? 'ミチ' : n;
}

// ============================================================
// AIなし版（デモ）: サーバーやAI（Ollama）がなくても動くように、決まった返事を返す
// ============================================================
// 切り替え:
//   デモ版（AIなし）  flutter run -d chrome                      （初期値）
//   AI版              flutter run -d chrome --dart-define=DEMO=false
const bool kDemoMode = bool.fromEnvironment('DEMO', defaultValue: true);

class ApiResponse {
  final int statusCode;
  final List<int> bodyBytes;
  ApiResponse(this.statusCode, this.bodyBytes);
}

// http.post と同じ形で呼べる。デモ版では、通信せずに、アプリの中で返事を作る
Future<ApiResponse> postApi(Uri url,
    {Map<String, String>? headers, Object? body}) async {
  if (kDemoMode) {
    // 考えているように見せるため、少しだけ待つ
    await Future.delayed(const Duration(milliseconds: 900));
    final req = jsonDecode(body as String) as Map<String, dynamic>;
    final Map<String, dynamic> out = url.path.endsWith('/api/feedback')
        ? MockAI.feedback(req)
        : MockAI.generateSteps(req);
    return ApiResponse(200, utf8.encode(jsonEncode(out)));
  }
  final r = await http.post(url, headers: headers, body: body);
  return ApiResponse(r.statusCode, r.bodyBytes);
}

class _MockStep {
  final String title; // やること（短く）
  final String hint; // 終わった目印
  const _MockStep(this.title, this.hint);
}

class MockAI {
  // 計画の案（「別の案を考える」で、順番に切り替わる）
  static const List<List<_MockStep>> _plans = [
    [
      _MockStep('目標を1行で書き出す', 'メモに1行'),
      _MockStep('必要なものを3つ挙げる', 'メモに3行'),
      _MockStep('今日5分だけ始める', '5分の作業'),
      _MockStep('1週間の予定を決める', '予定表1枚'),
      _MockStep('進み具合を見直す', '振り返り1行'),
    ],
    [
      _MockStep('理想の完成形を書く', '完成のイメージ'),
      _MockStep('今の状況を3つ書く', '現状メモ'),
      _MockStep('小さな目標を3つ決める', '目標リスト'),
      _MockStep('最初の1つを実行する', '1つ完了'),
      _MockStep('結果を1行で記録する', '記録1行'),
    ],
    [
      _MockStep('今日やる1つを決める', 'タスク1つ'),
      _MockStep('15分だけ取り組む', '15分の作業'),
      _MockStep('できたことをメモする', 'メモ1行'),
      _MockStep('明日の予定を決める', '予定1つ'),
      _MockStep('1週間を振り返る', '振り返り'),
    ],
  ];
  // stepの数を増やすときに、足すもの
  static const List<_MockStep> _extra = [
    _MockStep('周りの人に相談する', '相談1回'),
    _MockStep('作業場所を整える', '机を片付ける'),
    _MockStep('途中経過を見せる', '見せる1回'),
    _MockStep('ごほうびを決める', 'ごほうび1つ'),
  ];
  static const List<_MockStep> _easy = [
    _MockStep('今日1分だけ考える', '1分'),
    _MockStep('紙とペンを用意する', '用意できた'),
    _MockStep('1行だけ書いてみる', 'メモ1行'),
    _MockStep('明日も1分やる', '2日目'),
    _MockStep('できたら自分をほめる', 'ほめた'),
  ];
  static const List<_MockStep> _bold = [
    _MockStep('期限を自分で決める', '日付を決定'),
    _MockStep('毎日30分の時間を取る', '予定に入れる'),
    _MockStep('途中で人に見せる', '感想1つ'),
    _MockStep('苦手な部分に挑戦する', '1つ克服'),
    _MockStep('最終チェックをする', 'チェック完了'),
  ];
  static const List<_MockStep> _concrete = [
    _MockStep('目標を20字で書き出す', '20字のメモ'),
    _MockStep('必要なものを5つ挙げる', '5項目'),
    _MockStep('今日10分作業する', '10分'),
    _MockStep('7日分の予定を書く', '7日分'),
    _MockStep('毎週日曜に振り返る', '週1回'),
  ];

  static String _nameOf(Map<String, dynamic> req) {
    final p = req['persona'];
    if (p is Map) {
      final n = (p['nickname'] ?? '').toString().trim();
      if (n.isNotEmpty) return '${n}さん、';
    }
    return '';
  }

  // 今日〜期限を、stepの数で均等に分けて、日付をつける
  static List<Map<String, dynamic>> _toSteps(
      List<_MockStep> list, Map<String, dynamic> req) {
    final today = DateTime.tryParse((req['today'] ?? '').toString());
    final deadline = DateTime.tryParse((req['deadline'] ?? '').toString());
    final n = list.length;
    final out = <Map<String, dynamic>>[];
    for (var i = 0; i < n; i++) {
      String? start;
      String? end;
      if (today != null && deadline != null && !deadline.isBefore(today)) {
        final total = deadline.difference(today).inDays + 1;
        final a = (i * total / n).floor();
        var b = ((i + 1) * total / n).floor() - 1;
        if (b < a) b = a;
        start = isoDate(DateTime(today.year, today.month, today.day + a));
        end = isoDate(DateTime(today.year, today.month, today.day + b));
      }
      out.add({
        'id': i + 1,
        'title': list[i].title,
        'hint': list[i].hint,
        'status': '未達成',
        'start': start,
        'end': end,
      });
    }
    return out;
  }

  static Map<String, dynamic> _planResponse(
      List<Map<String, dynamic>> steps, String header) {
    final list = steps.map((s) => '${s['id']}. ${s['title']}').join('\n');
    const outro = 'この案でよければ「この案で決定」を押してください。変えたいときは、下のボタンか、文章で伝えてください。';
    return {
      'result': '$header\n\n【スケジュール一覧】\n$list\n\n$outro',
      'intro': header,
      'outro': outro,
      'options': ['この案で決定', '別の案を考える'],
      'isFinal': true,
      'steps': steps,
    };
  }

  static Map<String, dynamic> _textOnly(String text) => {
        'result': text,
        'options': [],
        'isFinal': false,
        'steps': [],
      };

  static String _consultReply(String text, String name) {
    String body;
    if (text.contains('やる気')) {
      body = 'やる気が出ない日は、誰にでもあります。まずは1分だけ、手を動かしてみましょう。';
    } else if (text.contains('やり方')) {
      body = '分からないときは、いちばん小さな一歩に分けてみましょう。今日はその1つだけで十分です。';
    } else if (text.contains('時間')) {
      body = '時間がない日は、5分だけでも続けることが大事です。5分でできる形にしてみましょう。';
    } else if (text.contains('不安')) {
      body = '不安になりますよね。その気持ちを一言メモに書いておくと、あとで振り返れます。';
    } else if (text.contains('難し')) {
      body = '難しく感じるのは、一歩が大きいからかもしれません。「計画づくり」で、もっと小さく分けられます。';
    } else {
      body = '話してくれてありがとう。まず、今日できそうな、いちばん小さなことを1つ決めてみましょう。';
    }
    return '$name$body';
  }

  static Map<String, dynamic> _edit(
      Map<String, dynamic> req, String text, List current) {
    final cur0 = current.isEmpty ? '' : current.first.toString();
    var baseIdx = 0;
    for (var i = 0; i < _plans.length; i++) {
      if (_plans[i].first.title == cur0) baseIdx = i;
    }

    List<_MockStep>? next;
    var header = '変更しました！';

    if (text.contains('別の案') || text.contains('作り直')) {
      next = _plans[(baseIdx + 1) % _plans.length];
      header = '別の案を作りました！';
    } else if (text.contains('もっと簡単')) {
      next = _easy;
    } else if (text.contains('挑戦的')) {
      next = _bold;
    } else if (text.contains('具体的')) {
      next = _concrete;
    } else {
      final m = RegExp(r'(\d+)\s*つ').firstMatch(text);
      if (m != null) {
        var n = int.parse(m.group(1)!);
        if (n < 2) n = 2;
        if (n > 9) n = 9;
        final list = <_MockStep>[..._plans[baseIdx]];
        for (final e in _extra) {
          if (list.length >= n) break;
          list.add(e);
        }
        next = list.sublist(0, n < list.length ? n : list.length);
      }
    }

    if (next == null) {
      return _textOnly(
          'デモ版では、決まった返事だけを返しています。「別の案を考える」や「stepを3つにする」などのボタンを押して、案が変わる様子を見てください。');
    }
    return _planResponse(_toSteps(next, req), header);
  }

  // 計画づくり・相談モードの返事
  static Map<String, dynamic> generateSteps(Map<String, dynamic> req) {
    final mode = (req['mode'] ?? '').toString();
    final detail = (req['detail'] ?? '').toString();
    final current = req['currentSteps'] is List ? req['currentSteps'] as List : [];
    final history = req['history'] is List ? req['history'] as List : [];

    if (mode == 'consult') {
      return _textOnly(_consultReply(detail, _nameOf(req)));
    }
    if (current.isNotEmpty) {
      return _edit(req, detail, current);
    }
    final header = history.isEmpty
        ? 'まずは1案を作りました！\n前提: デモ版のため、決まった案です'
        : 'スケジュールを作成しました！\n前提: デモ版のため、決まった案です';
    return _planResponse(_toSteps(_plans[0], req), header);
  }

  // stepを記録したあとの、感想
  static Map<String, dynamic> feedback(Map<String, dynamic> req) {
    final name = _nameOf(req);
    final result = (req['result'] ?? '').toString();
    final completed = req['completed'] == true;
    final done = req['doneCount'] is int ? req['doneCount'] as int : 0;
    String msg;
    if (completed) {
      msg = '目標達成、おめでとうございます！最後までやりきったこと、本当にすごいです。';
    } else if (result == 'できた') {
      const list = [
        'できたね、ナイス！一歩ずつ、ちゃんと進んでいます。',
        'いいペースです！この調子で、次も無理なく進めましょう。',
        '一つ終わりましたね。小さな達成が、大きな力になります。',
      ];
      msg = list[done % list.length];
    } else {
      const list = [
        'お疲れさま。できない日があっても大丈夫。次は、もっと小さな一歩から始めてみよう。',
        '正直に記録できたことが、すでに前進です。次は、5分だけやってみましょう。',
      ];
      msg = list[done % list.length];
    }
    return {'message': '$name$msg'};
  }
}

// ============================================================
// 実績（レベル・連続日数・バッジ）
// ============================================================
const List<int> kLevelXp = [0, 30, 80, 150, 250, 400, 600, 900, 1300, 1800];
const List<String> kLevelNames = [
  '最初の一歩',
  '歩き始め',
  'コツコツ見習い',
  'ペースメーカー',
  'やり抜く人',
  '挑戦者',
  '習慣マスター',
  '達人',
  '伝説の継続者',
  'レジェンド',
];

int levelOf(int xp) {
  var lv = 0;
  for (var i = 0; i < kLevelXp.length; i++) {
    if (xp >= kLevelXp[i]) lv = i;
  }
  return lv; // 0から始まる（画面には +1 して出す）
}

class StepStats {
  int doneSteps = 0; // 達成したstep
  int missedRecords = 0; // 「できなかった」と記録した数
  int doneGoals = 0; // 達成した目標
  int retries = 0; // できなかったstepを、あとで達成した数
  int memoCount = 0; // 一言メモを書いた数
  int totalRecords = 0; // 記録した数（達成 + できなかった）
  int autoSteps = 0; // まとめて達成にしたstep（XPやカレンダーには入れない）
  int streak = 0; // いまの連続日数
  int bestStreak = 0; // 最長の連続日数
  int xp = 0;
  final Map<String, int> doneByDay = {};
  final Map<String, int> missByDay = {};

  int get level => levelOf(xp);
}

StepStats computeStats() {
  final st = StepStats();
  for (final g in GoalRepo.goals) {
    if (g.isCompleted) st.doneGoals++;
    for (final step in g.steps) {
      final status = (step['status'] ?? '').toString();
      final d = DateTime.tryParse((step['recordedAt'] ?? '').toString());
      final key = d == null ? null : isoDate(d);
      if (status == '達成') {
        st.doneSteps++;
        if (step['auto'] == true) {
          st.autoSteps++;
        } else {
          st.totalRecords++;
          if (key != null) st.doneByDay[key] = (st.doneByDay[key] ?? 0) + 1;
        }
      } else if (status == 'できなかった') {
        st.missedRecords++;
        st.totalRecords++;
        if (key != null) st.missByDay[key] = (st.missByDay[key] ?? 0) + 1;
      }
      if (step['retried'] == true && status == '達成') st.retries++;
      if ((step['memo'] ?? '').toString().trim().isNotEmpty) st.memoCount++;
    }
  }
  st.xp = (st.doneSteps - st.autoSteps) * 10 +
      st.missedRecords * 3 +
      st.doneGoals * 50 +
      st.retries * 5;

  // 最長の連続日数
  final days = st.doneByDay.keys.toList()..sort();
  var run = 0;
  DateTime? prev;
  for (final k in days) {
    final cur = DateTime.tryParse(k);
    if (cur == null) continue;
    if (prev != null &&
        DateTime(prev.year, prev.month, prev.day + 1) == cur) {
      run++;
    } else {
      run = 1;
    }
    if (run > st.bestStreak) st.bestStreak = run;
    prev = cur;
  }

  // いまの連続日数（今日まだなら、昨日までを数える）
  var day = dateOnly(DateTime.now());
  if (!st.doneByDay.containsKey(isoDate(day))) {
    day = DateTime(day.year, day.month, day.day - 1);
  }
  var count = 0;
  while (st.doneByDay.containsKey(isoDate(day))) {
    count++;
    day = DateTime(day.year, day.month, day.day - 1);
  }
  st.streak = count;
  return st;
}

// ---------- バッジ（ランクつき: 銅 → 銀 → 金 → ダイヤ） ----------
const List<String> kTierNames = ['', '銅', '銀', '金', 'ダイヤ'];

LinearGradient tierGradient(int tier) {
  switch (tier) {
    case 1:
      return const LinearGradient(
        colors: [Color(0xFFB0662A), Color(0xFFEBAE72)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      );
    case 2:
      return const LinearGradient(
        colors: [Color(0xFF7F8A97), Color(0xFFD3DAE1)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      );
    case 3:
      return const LinearGradient(
        colors: [Color(0xFFD99100), Color(0xFFFFD45C)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      );
    case 4:
      return const LinearGradient(
        colors: [Color(0xFF58C8F2), Color(0xFFB983FF), Color(0xFFFFC857)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      );
    default:
      return const LinearGradient(
          colors: [Color(0xFFE6E0E0), Color(0xFFE6E0E0)]);
  }
}

Color tierAccent(int tier) {
  switch (tier) {
    case 1:
      return const Color(0xFFB0662A);
    case 2:
      return const Color(0xFF6E7A87);
    case 3:
      return const Color(0xFFC98A00);
    case 4:
      return const Color(0xFF7C5CFF);
    default:
      return Colors.black38;
  }
}

class BadgeFamily {
  final String name;
  final String desc;
  final IconData icon;
  final List<int> thresholds; // 銅・銀・金・ダイヤになる数
  final String unit;
  final int Function(StepStats) value;
  BadgeFamily(
      this.name, this.desc, this.icon, this.thresholds, this.unit, this.value);

  // 0 = まだ、1 = 銅、2 = 銀、3 = 金、4 = ダイヤ
  int tierOf(StepStats s) {
    final v = value(s);
    var t = 0;
    for (var i = 0; i < thresholds.length; i++) {
      if (v >= thresholds[i]) t = i + 1;
    }
    return t;
  }
}

final List<BadgeFamily> kBadgeFamilies = [
  BadgeFamily('連続日数', '続けて達成した日数', Icons.local_fire_department,
      [3, 7, 14, 30], '日', (s) => s.bestStreak),
  BadgeFamily('step達成', '達成したstepの数', Icons.directions_walk,
      [10, 30, 100, 300], 'step', (s) => s.doneSteps),
  BadgeFamily('目標達成', '達成した目標の数', Icons.emoji_events,
      [1, 3, 10, 30], '個', (s) => s.doneGoals),
  BadgeFamily('立ち直り', 'できなかったstepを、後で達成した数', Icons.replay,
      [1, 5, 15, 40], '回', (s) => s.retries),
  BadgeFamily('正直な記録', 'できなかったことも記録した数', Icons.edit_note,
      [1, 5, 15, 40], '回', (s) => s.missedRecords),
  BadgeFamily('一言メモ', '一言メモを書いた数', Icons.chat,
      [5, 20, 50, 100], '回', (s) => s.memoCount),
  BadgeFamily('記録マスター', '記録したstepの数', Icons.flag,
      [1, 10, 50, 150], '回', (s) => s.totalRecords),
];

// ランクに応じて、色が豪華になるメダル
class BadgeMedal extends StatelessWidget {
  final int tier;
  final IconData icon;
  final double size;
  const BadgeMedal({
    super.key,
    required this.tier,
    required this.icon,
    this.size = 52,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: tierGradient(tier),
        border: tier >= 3 ? Border.all(color: Colors.white, width: 2) : null,
        boxShadow: tier >= 3
            ? [
                BoxShadow(
                  color: tier == 4
                      ? const Color(0x66B983FF)
                      : const Color(0x88F5B335),
                  blurRadius: size * 0.3,
                  spreadRadius: 1,
                ),
              ]
            : null,
      ),
      child: Icon(icon,
          size: size * 0.5, color: tier == 0 ? Colors.white70 : Colors.white),
    );
  }
}

void openBadgeDemo() {
  navigatorKey.currentState?.push(
    MaterialPageRoute(builder: (_) => const BadgeDemoScreen()),
  );
}

Future<void> showBadgeGrant(BadgeFamily f, int tier,
    {int autoCloseMs = 0}) async {
  final nav = navigatorKey.currentState;
  if (nav == null) return;
  await nav.push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: false,
      barrierColor: const Color(0x99000000),
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (context, a1, a2) =>
          BadgeGrantPage(family: f, tier: tier, autoCloseMs: autoCloseMs),
      transitionsBuilder: (context, anim, a2, child) =>
          FadeTransition(opacity: anim, child: child),
    ),
  );
}

// 「バッジ獲得！」の演出（メダルが跳ねる → 文字がタイプされる）
class BadgeGrantPage extends StatefulWidget {
  final BadgeFamily family;
  final int tier;
  final int autoCloseMs; // 0 = 「閉じる」を押すまで
  const BadgeGrantPage({
    super.key,
    required this.family,
    required this.tier,
    this.autoCloseMs = 0,
  });

  @override
  State<BadgeGrantPage> createState() => _BadgeGrantPageState();
}

class _BadgeGrantPageState extends State<BadgeGrantPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 2600))
      ..forward();
    if (widget.autoCloseMs > 0) {
      Future.delayed(Duration(milliseconds: widget.autoCloseMs), () {
        if (mounted) Navigator.pop(context);
      });
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  String _typed(String text, double ms, double start, double perChar) {
    if (ms < start) return '';
    final n = ((ms - start) / perChar).floor().clamp(0, text.length).toInt();
    return text.substring(0, n);
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.family;
    final tier = widget.tier;
    final accent = tierAccent(tier);
    const counts = [0, 50, 70, 100, 150];

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          Positioned.fill(
            child: ConfettiLayer(
              count: counts[tier],
              burst: true,
              duration: const Duration(milliseconds: 3200),
            ),
          ),
          if (tier >= 3)
            const Positioned.fill(
              child: ConfettiLayer(
                  count: 50, duration: Duration(milliseconds: 3400)),
            ),
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: SoftCard(
                  padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
                  child: AnimatedBuilder(
                    animation: _c,
                    builder: (context, child) {
                      final ms = _c.value * 2600;
                      final scale = Curves.elasticOut
                          .transform((ms / 650).clamp(0.0, 1.0).toDouble());
                      final descOpacity =
                          ((ms - 1900) / 400).clamp(0.0, 1.0).toDouble();
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Transform.scale(
                            scale: scale,
                            child:
                                BadgeMedal(tier: tier, icon: f.icon, size: 120),
                          ),
                          const SizedBox(height: 18),
                          Text(
                            _typed('バッジ獲得！', ms, 600, 70),
                            style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w900,
                                color: accent),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _typed('${f.name} ・ ${kTierNames[tier]}', ms, 1200, 50),
                            style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: kText),
                          ),
                          const SizedBox(height: 6),
                          Opacity(
                            opacity: descOpacity,
                            child: Text(
                              '${f.desc}: ${f.thresholds[tier - 1]}${f.unit}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 12, color: Colors.black54),
                            ),
                          ),
                          if (widget.autoCloseMs == 0) ...[
                            const SizedBox(height: 18),
                            PillButton(
                                label: '閉じる',
                                onPressed: () => Navigator.pop(context)),
                          ],
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// 発表用: バッジのランクごとの「獲得」の演出を、順番に見せる画面
class BadgeDemoScreen extends StatefulWidget {
  const BadgeDemoScreen({super.key});

  @override
  State<BadgeDemoScreen> createState() => _BadgeDemoScreenState();
}

class _BadgeDemoScreenState extends State<BadgeDemoScreen> {
  bool _playing = false;

  Future<void> _playFamily(BadgeFamily f) async {
    if (_playing) return;
    setState(() => _playing = true);
    for (var t = 1; t <= 4; t++) {
      if (!mounted) return;
      await showBadgeGrant(f, t, autoCloseMs: 2800);
    }
    if (mounted) setState(() => _playing = false);
  }

  Widget _familyCard(BadgeFamily f) {
    return SoftCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(f.icon, color: kPrimary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(f.name,
                    style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: kText)),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(f.desc,
              style: const TextStyle(fontSize: 12, color: Colors.black54)),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: List.generate(4, (i) {
              final t = i + 1;
              return InkWell(
                onTap: _playing ? null : () => showBadgeGrant(f, t),
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Column(
                    children: [
                      BadgeMedal(tier: t, icon: f.icon, size: 50),
                      const SizedBox(height: 4),
                      Text(kTierNames[t],
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: tierAccent(t))),
                      Text('${f.thresholds[i]}${f.unit}',
                          style: const TextStyle(
                              fontSize: 11, color: Colors.black54)),
                    ],
                  ),
                ),
              );
            }),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: _playing ? null : () => _playFamily(f),
              icon: const Icon(Icons.play_arrow, color: kPrimary),
              label: const Text('銅 → ダイヤを順番に見せる',
                  style: TextStyle(
                      color: kPrimary, fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
            children: [
              const Text('バッジのデモ',
                  style: TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w900,
                      color: kPrimary)),
              const SizedBox(height: 4),
              const Text('発表用です。実際の記録や、XPは、変わりません。',
                  style: TextStyle(fontSize: 12, color: Colors.black54)),
              const SizedBox(height: 16),
              ...kBadgeFamilies.map(
                (f) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _familyCard(f),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================
// 初回起動の画面（デザイナー案）
// ============================================================
class OnboardingRepo {
  static const String _key = 'steplog_onboarded_v1';
  static final ValueNotifier<bool> done = ValueNotifier<bool>(false);

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      done.value = prefs.getBool(_key) ?? false;
    } catch (_) {
      done.value = true; // 読めなかったときは、初回の画面を出さない
    }
  }

  static Future<void> finish() async {
    done.value = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key, true);
    } catch (_) {
      // 保存に失敗しても、アプリは止めない
    }
  }
}

// 初回は、初期設定の画面。終わったら、ホームを出す
class AppGate extends StatelessWidget {
  const AppGate({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: OnboardingRepo.done,
      builder: (context, done, _) => done
          ? const HomeScreen()
          : OnboardingScreen(onFinish: OnboardingRepo.finish),
    );
  }
}

class _OnbProgress extends StatelessWidget {
  final double value;
  const _OnbProgress({required this.value});

  @override
  Widget build(BuildContext context) {
    final v = value.clamp(0.0, 1.0).toDouble();
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth.isFinite ? c.maxWidth : 200.0;
      const knob = 14.0;
      final x = (w - knob) * v;
      return SizedBox(
        height: 20,
        child: Stack(
          alignment: Alignment.centerLeft,
          children: [
            Container(
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFFE0E0E0),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Container(
              width: x + knob / 2,
              height: 4,
              decoration: BoxDecoration(
                color: kPrimary,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Positioned(
              left: x,
              child: Container(
                width: knob,
                height: knob,
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  border: Border.all(color: kPrimary, width: 2),
                ),
              ),
            ),
          ],
        ),
      );
    });
  }
}

class OnboardingScreen extends StatefulWidget {
  final Future<void> Function() onFinish;
  const OnboardingScreen({super.key, required this.onFinish});

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  // 0 = 表紙、1 = 名前、2 = 年齢、3 = 立場、4 = 性格、5 = 話し方、6 = 自分について、7 = ようこそ
  int _stage = 0;

  late final TextEditingController _name;
  late final TextEditingController _age;
  late final TextEditingController _aiName;
  String _status = '';
  List<String> _traits = [];
  String _tone = '';

  static const List<String> _statuses = ['学生', '社会人', 'その他'];
  static const List<String> _traitOptions = [
    '心配性',
    '三日坊主になりがち',
    'コツコツ型',
    '完璧主義',
    '人見知り',
    '気分にムラがある',
    'マイペース',
  ];
  static const List<String> _toneOptions = [
    'やさしく',
    '元気に',
    '落ち着いて',
    '先生みたいに',
    '友達みたいに',
  ];
  static const List<String> _headings = [
    '',
    '名前を入力してください',
    '年齢を入力してください',
    '立場を選択してください',
    '自分の性格を選択してください',
    '話し方を選択してください',
    'AIの呼び方を入力してください',
  ];
  // 質問1〜6の、進み具合（デザイン案の丸の位置）
  static const List<double> _progress = [0.0, 0.05, 0.22, 0.38, 0.55, 0.75, 0.92];

  Persona get _p => PersonaRepo.persona;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: _p.nickname);
    _age = TextEditingController(text: _p.age);
    // 初期の名前（ミチ）のときは、空にして、赤い例の文字を見せる
    _aiName = TextEditingController(text: _p.aiName == 'ミチ' ? '' : _p.aiName);
    _status = _p.status;
    _traits = List<String>.from(_p.traits);
    _tone = _p.tone;
  }

  @override
  void dispose() {
    _name.dispose();
    _age.dispose();
    _aiName.dispose();
    super.dispose();
  }

  // 今の質問の答えを、保存する
  void _commit() {
    switch (_stage) {
      case 1:
        _p.nickname = _name.text.trim();
        break;
      case 2:
        _p.age = toHalfWidthDigits(_age.text);
        _age.text = _p.age;
        break;
      case 3:
        _p.status = _status;
        break;
      case 4:
        _p.traits = List<String>.from(_traits);
        break;
      case 5:
        _p.tone = _tone;
        break;
      case 6:
        _p.aiName = _aiName.text.trim().isEmpty ? 'ミチ' : _aiName.text.trim();
        break;
    }
    PersonaRepo.save();
  }

  void _next() {
    _commit();
    FocusScope.of(context).unfocus();
    setState(() => _stage += 1);
  }

  // スキップ: この質問の答えは、保存しない
  void _skip() {
    FocusScope.of(context).unfocus();
    if (_stage == 0) {
      widget.onFinish();
    } else {
      setState(() => _stage += 1);
    }
  }

  void _back() {
    FocusScope.of(context).unfocus();
    if (_stage > 0) setState(() => _stage -= 1);
  }

  Widget _bottom({
    required String label,
    required VoidCallback onPressed,
    bool showSkip = true,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: double.infinity,
            height: 44,
            child: ElevatedButton(
              onPressed: onPressed,
              style: ElevatedButton.styleFrom(
                backgroundColor: kPrimary,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              child: Text(label,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.bold)),
            ),
          ),
          if (showSkip)
            TextButton(
              onPressed: _skip,
              child: const Text('スキップ',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: kPrimary)),
            )
          else
            const SizedBox(height: 48),
        ],
      ),
    );
  }

  Widget _topBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
      child: Row(
        children: [
          InkWell(
            onTap: _back,
            customBorder: const CircleBorder(),
            child: Container(
              width: 26,
              height: 26,
              decoration:
                  const BoxDecoration(color: kPrimary, shape: BoxShape.circle),
              child: const Icon(Icons.arrow_back, color: Colors.white, size: 16),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: _OnbProgress(value: _progress[_stage])),
        ],
      ),
    );
  }

  InputDecoration _fieldDecoration(String hint) {
    OutlineInputBorder border(double w) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: kPrimary, width: w),
        );
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(color: kPrimary, fontSize: 12),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: border(1),
      enabledBorder: border(1),
      focusedBorder: border(1.5),
    );
  }

  Widget _noteBox(TextEditingController c, {int minLines = 3}) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: kPrimary),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('自由記入',
              style: TextStyle(fontSize: 11, color: kPrimary)),
          TextField(
            controller: c,
            maxLines: 6,
            minLines: minLines,
            decoration: const InputDecoration(
              isDense: true,
              border: InputBorder.none,
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip(String label, bool on, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: on ? kPinkLight : Colors.white,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: on ? kPrimary : kPinkMid),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 12,
                color: on ? kPrimary : kText,
                fontWeight: on ? FontWeight.bold : FontWeight.normal)),
      ),
    );
  }

  Widget _questionContent() {
    switch (_stage) {
      case 1:
        return _OnbField(controller: _name, decoration: _fieldDecoration('名前'));
      case 2:
        // 全角（２０）でも、半角（20）でも入力できる
        return _OnbField(
          controller: _age,
          decoration: _fieldDecoration('年齢'),
          keyboardType: TextInputType.number,
        );
      case 3:
        return Column(
          children: _statuses.map((o) {
            final on = _status == o;
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: SizedBox(
                width: double.infinity,
                height: 40,
                child: OutlinedButton(
                  onPressed: () => setState(() => _status = on ? '' : o),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: on ? kPinkLight : Colors.white,
                    foregroundColor: kPrimary,
                    side: const BorderSide(color: kPrimary),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6)),
                  ),
                  child: Text(o,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.bold)),
                ),
              ),
            );
          }).toList(),
        );
      case 4:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _traitOptions.map((o) {
                final on = _traits.contains(o);
                return _chip(o, on, () {
                  setState(() {
                    if (on) {
                      _traits.remove(o);
                    } else {
                      _traits.add(o);
                    }
                  });
                });
              }).toList(),
            ),
          ],
        );
      case 5:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _toneOptions.map((o) {
                final on = _tone == o;
                return _chip(o, on, () => setState(() => _tone = on ? '' : o));
              }).toList(),
            ),
          ],
        );
      default:
        return _OnbField(
            controller: _aiName, decoration: _fieldDecoration('例: ミチ'));
    }
  }

  Widget _splash() {
    return Column(
      children: [
        const Expanded(
          child: Center(child: LogoImage(height: 56)),
        ),
        _bottom(label: 'スタート', onPressed: _next),
      ],
    );
  }

  Widget _question() {
    return Column(
      children: [
        _topBar(),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 28, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_headings[_stage],
                    style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: kText)),
                const SizedBox(height: 18),
                _questionContent(),
              ],
            ),
          ),
        ),
        _bottom(label: '次へ', onPressed: _next),
      ],
    );
  }

  Widget _welcome() {
    final name = _p.nickname.trim();
    return Column(
      children: [
        Expanded(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(name.isEmpty ? 'ようこそ！' : 'ようこそ、$nameさん！',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        color: kText)),
                const SizedBox(height: 10),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const LogoImage(height: 14),
                    const Text('を始めよう！',
                        style: TextStyle(fontSize: 12, color: kPrimary)),
                  ],
                ),
              ],
            ),
          ),
        ),
        _bottom(
            label: 'スタート',
            onPressed: () => widget.onFinish(),
            showSkip: false),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (_stage == 0) {
      body = _splash();
    } else if (_stage >= 7) {
      body = _welcome();
    } else {
      body = _question();
    }

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child: KeyedSubtree(key: ValueKey(_stage), child: body),
            ),
          ),
        ),
      ),
    );
  }
}

class _OnbField extends StatelessWidget {
  final TextEditingController controller;
  final InputDecoration decoration;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? formatters;
  const _OnbField({
    required this.controller,
    required this.decoration,
    this.keyboardType,
    this.formatters,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      inputFormatters: formatters,
      decoration: decoration,
    );
  }
}

// ============================================================
// 画面移動の道具
// ============================================================
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

// ホームの表示切り替え（0 = ホーム、3 = 進行状況、4 = マイページ）
final ValueNotifier<int> homeTab = ValueNotifier<int>(0);
// 進行状況画面の「達成した目標」「進行中の目標」の切り替え
final ValueNotifier<bool> recordsShowDone = ValueNotifier<bool>(false);
// 進行状況画面で、開いている目標のid
final ValueNotifier<String?> expandedGoalId = ValueNotifier<String?>(null);

void goHomeTab(int tab) {
  homeTab.value = tab;
  navigatorKey.currentState?.popUntil((route) => route.isFirst);
}

void showGoalRecords(Goal g) {
  recordsShowDone.value = g.isCompleted;
  expandedGoalId.value = g.id;
  goHomeTab(3);
}

Future<void> startNewGoal() async {
  final nav = navigatorKey.currentState;
  if (nav == null) return;
  nav.popUntil((route) => route.isFirst);
  final created = await nav.push<Goal>(
    MaterialPageRoute(builder: (_) => const NewGoalScreen()),
  );
  if (created != null) {
    await openChat(created);
  }
}

Future<void> openGoal(Goal g) async {
  if (g.isStarted) {
    showGoalRecords(g);
  } else {
    await openChat(g);
  }
}

Future<void> openChat(Goal g) async {
  final nav = navigatorKey.currentState;
  if (nav == null) return;
  final result = await nav.push<String>(
    MaterialPageRoute(builder: (_) => ChatPlanScreen(goal: g)),
  );
  if (result == 'start') {
    showGoalRecords(g);
  }
}

// 目標を選ぶ下からのメニュー
Future<Goal?> pickGoal({
  bool onlyStarted = false,
  bool allowNew = false,
  String title = '目標を選ぶ',
}) async {
  final ctx = navigatorKey.currentState?.overlay?.context;
  if (ctx == null) return null;
  final candidates = GoalRepo.goals
      .where((g) => !g.isCompleted && (!onlyStarted || g.isStarted))
      .toList();
  if (candidates.isEmpty) return null;

  return showModalBottomSheet<Goal>(
    context: ctx,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (sheetContext) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.bold, color: kText)),
              const SizedBox(height: 12),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: candidates.map((g) {
                    final sub = g.isStarted
                        ? '${g.doneCount}/${g.steps.length} step'
                        : '計画づくり中';
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                        color: kBg,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: ListTile(
                        title: Text(g.title,
                            style:
                                const TextStyle(fontWeight: FontWeight.bold)),
                        subtitle: Text(sub),
                        trailing:
                            const Icon(Icons.chevron_right, color: kPrimary),
                        onTap: () => Navigator.pop(sheetContext, g),
                      ),
                    );
                  }).toList(),
                ),
              ),
              if (allowNew)
                TextButton.icon(
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    startNewGoal();
                  },
                  icon: const Icon(Icons.add, color: kPrimary),
                  label: const Text('新しい目標を作る',
                      style: TextStyle(color: kPrimary)),
                ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> openChatTab() async {
  final nav = navigatorKey.currentState;
  if (nav == null) return;
  nav.popUntil((route) => route.isFirst);
  final active = GoalRepo.goals.where((g) => !g.isCompleted).toList();
  if (active.isEmpty) {
    await startNewGoal();
    return;
  }
  if (active.length == 1) {
    await openChat(active.first);
    return;
  }
  final picked = await pickGoal(title: 'どの目標について話す？', allowNew: true);
  if (picked != null) {
    await openChat(picked);
  }
}

// 何日連続で、stepを達成しているか（今日まだなら、昨日までを数える）
int streakDays() {
  final days = <String>{};
  for (final g in GoalRepo.goals) {
    for (final st in g.steps) {
      if (st['status'] == '達成') {
        final d = DateTime.tryParse((st['recordedAt'] ?? '').toString());
        if (d != null) days.add(isoDate(d));
      }
    }
  }
  var day = dateOnly(DateTime.now());
  if (!days.contains(isoDate(day))) {
    day = DateTime(day.year, day.month, day.day - 1);
  }
  var count = 0;
  while (days.contains(isoDate(day))) {
    count++;
    day = DateTime(day.year, day.month, day.day - 1);
  }
  return count;
}

Future<void> openConsult(Goal g, {String? focusStep}) async {
  final nav = navigatorKey.currentState;
  if (nav == null) return;
  await nav.push(
    MaterialPageRoute(
      builder: (_) =>
          ChatPlanScreen(goal: g, startInConsult: true, focusStep: focusStep),
    ),
  );
}

void openProfileSettings() {
  navigatorKey.currentState?.push(
    MaterialPageRoute(builder: (_) => const ProfileSettingsScreen()),
  );
}

class ProfileSettingsScreen extends StatelessWidget {
  const ProfileSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(),
      bottomNavigationBar: const AppBottomBar(),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: const ProfileBody(rev: 0),
        ),
      ),
    );
  }
}

// ---------- お祝い（クラッカー・紙吹雪） ----------
class _Particle {
  final double x; // 降る紙吹雪: 横の位置（0〜1）
  final double delay;
  final double speed;
  final double size;
  final double rot;
  final double spin;
  final double drift;
  final Color color;
  final double originX; // クラッカー: 打ち上げる位置（0〜1）
  final double vx; // クラッカー: 横の速さ（ピクセル/秒）
  final double vy; // クラッカー: 縦の速さ（ピクセル/秒、上向きはマイナス）
  _Particle({
    required this.x,
    required this.delay,
    required this.speed,
    required this.size,
    required this.rot,
    required this.spin,
    required this.drift,
    required this.color,
    required this.originX,
    required this.vx,
    required this.vy,
  });
}

class ConfettiLayer extends StatefulWidget {
  final int count;
  final Duration duration;
  // true = クラッカー（画面の下の左右から打ち上がる）、false = 上から降る
  final bool burst;
  const ConfettiLayer({
    super.key,
    this.count = 60,
    this.duration = const Duration(milliseconds: 2800),
    this.burst = false,
  });

  @override
  State<ConfettiLayer> createState() => _ConfettiLayerState();
}

class _ConfettiLayerState extends State<ConfettiLayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final List<_Particle> _particles;

  @override
  void initState() {
    super.initState();
    final r = math.Random();
    const colors = [
      kPrimary,
      kPinkMid,
      Color(0xFFFFC857),
      Color(0xFF6BCB77),
      Color(0xFF4D96FF),
      Color(0xFFB983FF),
    ];
    _particles = List.generate(widget.count, (i) {
      final fromLeft = r.nextBool();
      return _Particle(
        x: r.nextDouble(),
        delay: widget.burst ? r.nextDouble() * 0.08 : r.nextDouble() * 0.4,
        speed: 0.65 + r.nextDouble() * 0.35,
        size: 9 + r.nextDouble() * 9,
        rot: r.nextDouble() * 6.28,
        spin: 0.5 + r.nextDouble() * 1.5,
        drift: 0.3 + r.nextDouble(),
        color: colors[r.nextInt(colors.length)],
        originX: fromLeft ? 0.08 : 0.92,
        vx: (fromLeft ? 1 : -1) * (150 + r.nextDouble() * 450),
        vy: -(700 + r.nextDouble() * 800),
      );
    });
    _controller = AnimationController(vsync: this, duration: widget.duration)
      ..forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final seconds = widget.duration.inMilliseconds / 1000.0;
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) => CustomPaint(
          painter: _ConfettiPainter(
              _particles, _controller.value, widget.burst, seconds),
          size: Size.infinite,
        ),
      ),
    );
  }
}

class _ConfettiPainter extends CustomPainter {
  final List<_Particle> particles;
  final double t;
  final bool burst;
  final double seconds;
  _ConfettiPainter(this.particles, this.t, this.burst, this.seconds);

  @override
  void paint(Canvas canvas, Size size) {
    for (final p in particles) {
      final local = ((t - p.delay) / (1 - p.delay)).clamp(0.0, 1.0).toDouble();
      if (local <= 0) continue;

      double x;
      double y;
      if (burst) {
        // 下の左右から打ち上げて、重力で落ちてくる
        final tt = local * seconds;
        x = size.width * p.originX + p.vx * tt;
        y = size.height + 10 + p.vy * tt + 0.5 * 1100 * tt * tt;
        if (tt > 0.3 && y > size.height + 40) continue;
      } else {
        x = size.width * p.x + math.sin(local * 6 + p.rot) * 30 * p.drift;
        y = -20 + (size.height + 40) * local * p.speed;
      }

      final opacity = local > 0.8 ? (1 - local) / 0.2 : 1.0;
      final paint = Paint()..color = p.color.withOpacity(opacity);
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(p.rot + local * 8 * p.spin);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
              center: Offset.zero, width: p.size, height: p.size * 0.5),
          const Radius.circular(2),
        ),
        paint,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _ConfettiPainter oldDelegate) =>
      oldDelegate.t != t;
}

// stepを「できた」にしたとき、クラッカーの中央に出る演出
// チェックが跳ねる → XPが数字で増える → レベルアップ・バッジが1文字ずつ現れる
class StepRewardPop extends StatefulWidget {
  final int xp;
  final List<String> lines;
  final int durationMs;
  final List<int> lineTiers; // 各行のランク（0 = ふつうの色、1〜4 = 銅・銀・金・ダイヤ）
  const StepRewardPop({
    super.key,
    required this.xp,
    required this.lines,
    required this.durationMs,
    this.lineTiers = const [],
  });

  @override
  State<StepRewardPop> createState() => _StepRewardPopState();
}

class _StepRewardPopState extends State<StepRewardPop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
        vsync: this, duration: Duration(milliseconds: widget.durationMs))
      ..forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final total = widget.durationMs.toDouble();
    return IgnorePointer(
      child: Center(
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, child) {
            final ms = _c.value * total;
            final fade = ms > total - 500
                ? ((total - ms) / 500).clamp(0.0, 1.0).toDouble()
                : 1.0;
            final checkScale = Curves.elasticOut
                .transform((ms / 450).clamp(0.0, 1.0).toDouble());

            final List<Widget> items = [
              Transform.scale(
                scale: checkScale,
                child: Container(
                  width: 120,
                  height: 120,
                  decoration: const BoxDecoration(
                    color: kPrimary,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                          color: Color(0x55EE5F63),
                          blurRadius: 28,
                          spreadRadius: 8),
                    ],
                  ),
                  child: const Icon(Icons.check, color: Colors.white, size: 72),
                ),
              ),
            ];

            // XPが、0から数字で増える
            if (widget.xp > 0 && ms > 350) {
              final p = ((ms - 350) / 700).clamp(0.0, 1.0).toDouble();
              final shown = (widget.xp * Curves.easeOut.transform(p)).round();
              final scale = 0.6 + 0.4 * Curves.easeOutBack.transform(p);
              items.add(const SizedBox(height: 14));
              items.add(
                Transform.scale(
                  scale: scale,
                  child: Text(
                    '+$shown XP',
                    style: const TextStyle(
                      fontSize: 40,
                      fontWeight: FontWeight.w900,
                      color: kPrimary,
                      shadows: [Shadow(color: Colors.white, blurRadius: 10)],
                    ),
                  ),
                ),
              );
            }

            // レベルアップ・バッジが、タイプライターのように1文字ずつ
            for (var i = 0; i < widget.lines.length; i++) {
              final start = 1100.0 + i * 1300.0;
              if (ms < start) continue;
              final line = widget.lines[i];
              final n =
                  ((ms - start) / 45).floor().clamp(0, line.length).toInt();
              final typing = n < line.length;
              final tier = i < widget.lineTiers.length ? widget.lineTiers[i] : 0;
              items.add(const SizedBox(height: 10));
              items.add(
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  decoration: BoxDecoration(
                    color: tier > 0 ? null : kPrimary,
                    gradient: tier > 0 ? tierGradient(tier) : null,
                    borderRadius: BorderRadius.circular(22),
                    boxShadow: const [
                      BoxShadow(
                          color: kShadow, blurRadius: 8, offset: Offset(0, 3)),
                    ],
                  ),
                  child: Text(
                    line.substring(0, n) + (typing ? '|' : ''),
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.bold),
                  ),
                ),
              );
            }

            return Opacity(
              opacity: fade,
              child: Column(mainAxisSize: MainAxisSize.min, children: items),
            );
          },
        ),
      ),
    );
  }
}

Future<void> showCelebration({
  required String title,
  required String message,
  List<String> chips = const [],
}) async {
  final nav = navigatorKey.currentState;
  if (nav == null) return;
  await nav.push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: false,
      barrierColor: const Color(0x99000000),
      transitionDuration: const Duration(milliseconds: 250),
      pageBuilder: (context, a1, a2) =>
          CelebrationPage(title: title, message: message, chips: chips),
      transitionsBuilder: (context, anim, a2, child) =>
          FadeTransition(opacity: anim, child: child),
    ),
  );
}

class CelebrationPage extends StatelessWidget {
  final String title;
  final String message;
  final List<String> chips;
  const CelebrationPage({
    super.key,
    required this.title,
    required this.message,
    this.chips = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          const Positioned.fill(
            child: ConfettiLayer(
                count: 110, burst: true, duration: Duration(milliseconds: 3400)),
          ),
          const Positioned.fill(
            child: ConfettiLayer(
                count: 60, duration: Duration(milliseconds: 3400)),
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: SoftCard(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.emoji_events,
                          size: 76, color: kPrimary),
                      const SizedBox(height: 12),
                      Text(title,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.w900,
                              color: kPrimary)),
                      const SizedBox(height: 10),
                      Text(message,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 16, height: 1.6, color: kText)),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.center,
                        children: chips
                            .map((c) => Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: kPinkLight,
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(c,
                                      style: const TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.bold,
                                          color: kPrimary)),
                                ))
                            .toList(),
                      ),
                      const SizedBox(height: 20),
                      PillButton(
                          label: '続ける',
                          onPressed: () => Navigator.pop(context)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// 記録ずみのstepは「振り返り」、まだのstepは「記録」の画面を開く
Future<void> openStepTap(Goal g, Map<String, dynamic> step) async {
  final status = (step['status'] ?? '未達成').toString();
  if (status == '達成' || status == 'できなかった') {
    await openStepReview(g, step);
  } else {
    await openStepRecord(g, step);
  }
}

Future<void> openStepReview(Goal g, Map<String, dynamic> step) async {
  final nav = navigatorKey.currentState;
  if (nav == null) return;
  await nav.push(
    MaterialPageRoute(builder: (_) => StepReviewScreen(goal: g, step: step)),
  );
}

class StepReviewScreen extends StatefulWidget {
  final Goal goal;
  final Map<String, dynamic> step;
  const StepReviewScreen({super.key, required this.goal, required this.step});

  @override
  State<StepReviewScreen> createState() => _StepReviewScreenState();
}

class _StepReviewScreenState extends State<StepReviewScreen> {
  String _dateText() {
    final d = DateTime.tryParse((widget.step['recordedAt'] ?? '').toString());
    if (d == null) return '';
    return '${d.month}月${d.day}日に記録';
  }

  Widget _card(String label, Widget child) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: kPinkMid),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: const TextStyle(
                  fontSize: 13, fontWeight: FontWeight.bold, color: kPrimary)),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final goal = widget.goal;
    final step = widget.step;
    final index = goal.steps.indexOf(step);
    final no = index < 0 ? 1 : index + 1;
    final done = step['status'] == '達成';
    final auto = step['auto'] == true;
    final memo = (step['memo'] ?? '').toString().trim();
    final hint = (step['hint'] ?? '').toString();
    final feedback = (step['feedback'] ?? '').toString().trim();
    final dateText = auto ? 'まとめて達成にしました' : _dateText();

    return Scaffold(
      appBar: AppBar(),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    StepNo(n: no, size: 36),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(step['title'].toString(),
                          style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              color: kText)),
                    ),
                  ],
                ),
                if (hint.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text('終わった目印: $hint',
                        style: const TextStyle(
                            fontSize: 13, color: Colors.black54)),
                  ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: done ? kPrimary : const Color(0xFFFFE9C7),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(done ? Icons.check : Icons.close,
                              size: 18,
                              color: done ? Colors.white : Colors.deepOrange),
                          const SizedBox(width: 4),
                          Text(done ? 'できた' : 'できなかった',
                              style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color:
                                      done ? Colors.white : Colors.deepOrange)),
                        ],
                      ),
                    ),
                    if (dateText.isNotEmpty) ...[
                      const SizedBox(width: 10),
                      Text(dateText,
                          style: const TextStyle(
                              fontSize: 13, color: Colors.black54)),
                    ],
                  ],
                ),
                const SizedBox(height: 24),
                _card(
                  '一言メモ',
                  Text(memo.isEmpty ? '（メモはありません）' : memo,
                      style: const TextStyle(
                          fontSize: 16, height: 1.7, color: kText)),
                ),
                _card(
                  '${aiName}のコメント',
                  Text(feedback.isEmpty ? '（まだコメントはありません）' : feedback,
                      style: const TextStyle(
                          fontSize: 16, height: 1.7, color: kText)),
                ),
                const SizedBox(height: 8),
                PillButton(
                  label: '記録を直す',
                  onPressed: () async {
                    await openStepRecord(goal, step);
                    if (mounted) setState(() {});
                  },
                ),
                TextButton.icon(
                  onPressed: () =>
                      openConsult(goal, focusStep: step['title'].toString()),
                  icon:
                      const Icon(Icons.chat_bubble_outline, color: kPrimary),
                  label: const Text('このstepについて相談する',
                      style: TextStyle(
                          color: kPrimary, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> openStepRecord(Goal g, Map<String, dynamic> step) async {
  final nav = navigatorKey.currentState;
  if (nav == null) return;
  await nav.push(
    MaterialPageRoute(builder: (_) => StepRecordScreen(goal: g, step: step)),
  );
}

Future<void> confirmDeleteGoal(BuildContext context, Goal g) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('この目標を削除しますか？'),
      content: Text('「${g.title}」の会話と記録が消えます。'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('やめる'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('削除する'),
        ),
      ],
    ),
  );
  if (ok == true) {
    if (expandedGoalId.value == g.id) expandedGoalId.value = null;
    await GoalRepo.remove(g);
  }
}

// ============================================================
// 共通の部品
// ============================================================
class SoftCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color color;
  const SoftCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.color = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(20),
        boxShadow: const [
          BoxShadow(color: kShadow, blurRadius: 8, offset: Offset(0, 2)),
        ],
      ),
      child: child,
    );
  }
}

class ArrowCircle extends StatelessWidget {
  final VoidCallback onTap;
  const ArrowCircle({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: Container(
        width: 28,
        height: 28,
        decoration:
            const BoxDecoration(color: kPrimary, shape: BoxShape.circle),
        child: const Icon(Icons.chevron_right, color: Colors.white, size: 20),
      ),
    );
  }
}

class PillButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  const PillButton({super.key, required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return ElevatedButton(
      onPressed: onPressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: kPrimary,
        foregroundColor: Colors.white,
        elevation: 0,
        padding: const EdgeInsets.symmetric(vertical: 16),
        shape: const StadiumBorder(),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(width: 8),
          const Icon(Icons.chevron_right, size: 22),
        ],
      ),
    );
  }
}

class StepNo extends StatelessWidget {
  final int n;
  final double size;
  final bool filled; // true = 塗りつぶし、false = 白地に枠線
  const StepNo({super.key, required this.n, this.size = 28, this.filled = true});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: filled ? kPrimary : Colors.white,
            shape: BoxShape.circle,
            border: filled ? null : Border.all(color: kPrimary, width: 1.5),
          ),
          child: Text(
            '$n',
            style: TextStyle(
                color: filled ? Colors.white : kPrimary,
                fontSize: size * 0.55,
                fontWeight: FontWeight.bold),
          ),
        ),
        const SizedBox(width: 2),
        const Text(
          'step',
          style: TextStyle(
              fontSize: 11, color: kPrimary, fontWeight: FontWeight.bold),
        ),
      ],
    );
  }
}

// デザイン案❷の、丸いstep表示
class StepPill extends StatelessWidget {
  final int n;
  final String title;
  final String dateText;
  final String hint;
  const StepPill({
    super.key,
    required this.n,
    required this.title,
    this.dateText = '',
    this.hint = '',
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(6, 6, 12, 6),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF1F1),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: kPinkMid),
      ),
      child: Row(
        children: [
          StepNo(n: n, size: 34),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style:
                      const TextStyle(fontSize: 15, color: kText, height: 1.3),
                ),
                if (hint.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text('目印: $hint',
                        style: const TextStyle(
                            fontSize: 11, color: Colors.black54)),
                  ),
              ],
            ),
          ),
          if (dateText.isNotEmpty) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: kPrimary),
              ),
              child: Text(dateText,
                  style: const TextStyle(fontSize: 11, color: kPrimary)),
            ),
          ],
        ],
      ),
    );
  }
}

class StepProgressBar extends StatelessWidget {
  final double value;
  final bool showFlag; // true = 右はしに、ゴールの旗を出す
  const StepProgressBar({super.key, required this.value, this.showFlag = false});

  @override
  Widget build(BuildContext context) {
    final v = value.clamp(0.0, 1.0).toDouble();
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth.isFinite ? c.maxWidth : 200.0;
      const knob = 18.0;
      final x = (w - knob) * v;
      final runnerX = x - 4 < 0 ? 0.0 : x - 4;
      return SizedBox(
        height: 44,
        child: Stack(
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: 26,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: v,
                  minHeight: 8,
                  backgroundColor: const Color(0xFFE0E0E0),
                  color: kPrimary,
                ),
              ),
            ),
            if (showFlag)
              const Positioned(
                right: 0,
                top: 2,
                child: Icon(Icons.flag, color: kPrimary, size: 24),
              ),
            Positioned(
              left: runnerX,
              top: 0,
              child:
                  const Icon(Icons.directions_run, color: kPrimary, size: 26),
            ),
            Positioned(
              left: x,
              top: 21,
              child: Container(
                width: knob,
                height: knob,
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  border: Border.all(color: kPrimary, width: 3),
                ),
              ),
            ),
          ],
        ),
      );
    });
  }
}

// ============================================================
// 全画面共通の下のメニュー
// ============================================================
class AppBottomBar extends StatelessWidget {
  // 0 = ホーム、1 = チャット、3 = 進行状況、4 = マイページ、-1 = どれでもない
  final int current;
  const AppBottomBar({super.key, this.current = -1});

  Widget _icon(IconData icon, bool selected, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      customBorder: const CircleBorder(),
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: selected ? kPinkLight : Colors.transparent,
        ),
        child: Icon(icon, color: selected ? kPrimary : Colors.black87),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // キーボードが出ている間は、入力のじゃまにならないよう隠す
    if (MediaQuery.of(context).viewInsets.bottom > 0) {
      return const SizedBox.shrink();
    }

    return SafeArea(
      top: false,
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Container(
            height: 60,
            margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(40),
              boxShadow: const [
                BoxShadow(color: kShadow, blurRadius: 12, offset: Offset(0, 4)),
              ],
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _icon(Icons.home_outlined, current == 0, () => goHomeTab(0)),
                _icon(Icons.chat_bubble_outline, current == 1, openChatTab),
                InkWell(
                  onTap: startNewGoal,
                  customBorder: const CircleBorder(),
                  child: Container(
                    width: 50,
                    height: 50,
                    decoration: const BoxDecoration(
                      color: kPrimary,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.add, color: Colors.white, size: 28),
                  ),
                ),
                _icon(Icons.event_note_outlined, current == 3,
                    () => goHomeTab(3)),
                _icon(Icons.emoji_events_outlined, current == 4,
                    () => goHomeTab(4)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================
// アプリの入口
// ============================================================
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await GoalRepo.load();
  await PersonaRepo.load();
  await OnboardingRepo.load();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'steplog',
      navigatorKey: navigatorKey,
      debugShowCheckedModeBanner: false,
      // 日本語（カレンダーの「日・月・火…」「キャンセル」なども日本語になる）
      locale: const Locale('ja', 'JP'),
      supportedLocales: const [Locale('ja', 'JP')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      // 端末の文字サイズ設定を、そのまま生かす
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        final base = mq.textScaler.scale(1.0);
        return MediaQuery(
          data: mq.copyWith(textScaler: TextScaler.linear(base * 1.0)),
          child: child ?? const SizedBox.shrink(),
        );
      },
      theme: ThemeData(
        fontFamily: 'NotoSansJP',
        colorScheme:
            ColorScheme.fromSeed(seedColor: kPrimary).copyWith(primary: kPrimary),
        scaffoldBackgroundColor: kBgGray,
        useMaterial3: true,
        // 入力欄の「例」の文字は、赤。入力すると消える
        inputDecorationTheme: const InputDecorationTheme(
          hintStyle: TextStyle(color: kPrimary),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          foregroundColor: kPrimary,
        ),
      ),
      home: const AppGate(),
    );
  }
}

// ============================================================
// ルート画面（ホーム・進行状況・マイページを切り替える）
// ============================================================
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: homeTab,
      builder: (context, tab, _) {
        return ValueListenableBuilder<int>(
          valueListenable: GoalRepo.revision,
          builder: (context, rev, child) {
            Widget body;
            if (tab == 3) {
              body = RecordsBody(rev: rev);
            } else if (tab == 4) {
              body = ProfileBody(rev: rev, achievements: true);
            } else {
              body = HomeBody(rev: rev);
            }
            final content = Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: body,
              ),
            );
            return Scaffold(
              // 背景: ホーム・実績 = FCFCFC、進行状況 = 白、そのほか = F6F6F6
              backgroundColor: tab == 3
                  ? Colors.white
                  : ((tab == 0 || tab == 4) ? kBgHome : null),
              bottomNavigationBar: AppBottomBar(current: tab),
              // ホームは、上のオレンジの帯が画面の端まで広がるので、SafeAreaを使わない
              body: tab == 0 ? content : SafeArea(child: content),
            );
          },
        );
      },
    );
  }
}

// ============================================================
// ❶ ホーム
// ============================================================
class HomeBody extends StatelessWidget {
  final int rev;
  const HomeBody({super.key, required this.rev});

  static const Color _orange = Color(0xFFF5A623);
  static const Color _pink = Color(0xFFF06292);
  static const Color _blue = Color(0xFF5BB8F5);
  static const Color _gold = Color(0xFFF5B335);

  Goal? _currentGoal() {
    final id = GoalRepo.currentId;
    if (id != null) {
      for (final g in GoalRepo.goals) {
        if (g.id == id && g.isStarted && !g.isCompleted) return g;
      }
    }
    for (final g in GoalRepo.goals) {
      if (g.isStarted && !g.isCompleted) return g;
    }
    return null;
  }

  // 上の、オレンジの帯
  Widget _header(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(16, top + 10, 16, 14),
      decoration: const BoxDecoration(
        color: kPrimary,
        borderRadius: BorderRadius.only(
          bottomLeft: Radius.circular(28),
          bottomRight: Radius.circular(28),
        ),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          const LogoImage(height: 26, white: true),
          Align(
            alignment: Alignment.centerRight,
            child: InkWell(
              onTap: openProfileSettings,
              customBorder: const CircleBorder(),
              child: Container(
                width: 38,
                height: 38,
                decoration: const BoxDecoration(
                    color: Colors.white, shape: BoxShape.circle),
                child: const Icon(Icons.person, color: kPrimary, size: 22),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statPill({
    required IconData icon,
    required Color color,
    required List<InlineSpan> spans,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color, width: 1.5),
          boxShadow: const [
            BoxShadow(color: Color(0x1A000000), blurRadius: 6, offset: Offset(0, 2)),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 6),
            Text.rich(TextSpan(children: spans)),
          ],
        ),
      ),
    );
  }

  // 「現在の目標」のカード
  Widget _mainCard(Goal g) {
    final todo = g.steps.where((s) => s['status'] != '達成').take(3).toList();
    final multiple =
        GoalRepo.goals.where((x) => x.isStarted && !x.isCompleted).length > 1;

    final List<Widget> rows = [];
    for (var i = 0; i < todo.length; i++) {
      final step = todo[i];
      final no = g.steps.indexOf(step) + 1;
      rows.add(
        Container(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: kPrimary, width: 1)),
          ),
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
          child: Row(
            children: [
              StepNo(n: no, size: 26, filled: i == 0),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  step['title'].toString(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, color: kText),
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: () => openStepRecord(g, step),
                customBorder: const CircleBorder(),
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: kPrimary, width: 1.5),
                  ),
                  child: i == 0
                      ? const Icon(Icons.check, color: kPrimary, size: 20)
                      : null,
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (rows.isEmpty) {
      rows.add(
        Container(
          decoration: const BoxDecoration(
            border: Border(top: BorderSide(color: kPrimary, width: 1)),
          ),
          padding: const EdgeInsets.all(14),
          child: const Text('全部終わったよ！',
              style: TextStyle(fontSize: 14, color: kText)),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: kPrimary, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: kPrimary,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            child: Row(
              children: [
                const Expanded(
                  child: Text('現在の目標',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Colors.white)),
                ),
                if (multiple)
                  InkWell(
                    onTap: () async {
                      final picked = await pickGoal(
                          onlyStarted: true, title: '現在の目標にする目標を選ぶ');
                      if (picked != null) {
                        await GoalRepo.setCurrent(picked.id);
                      }
                    },
                    child: const Text('変更 >',
                        style: TextStyle(fontSize: 12, color: Colors.white)),
                  ),
              ],
            ),
          ),
          InkWell(
            onTap: () => openGoal(g),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          g.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.bold,
                              color: kText),
                        ),
                      ),
                      ArrowCircle(onTap: () => openGoal(g)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: StepProgressBar(
                            value: g.progress, showFlag: true),
                      ),
                      const SizedBox(width: 10),
                      Text('${g.doneCount}',
                          style: const TextStyle(
                              fontSize: 30,
                              fontWeight: FontWeight.w900,
                              color: kPrimary)),
                      Text('/${g.steps.length}',
                          style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                              color: kPrimary)),
                      const Padding(
                        padding: EdgeInsets.only(bottom: 4, left: 2),
                        child: Text('step',
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: Colors.black54)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          ...rows,
        ],
      ),
    );
  }

  // 目標がまだないときの画面
  Widget _emptyCard() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 22),
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: kPrimary, width: 1.5),
      ),
      child: Column(
        children: [
          Container(
            width: 68,
            height: 68,
            decoration:
                const BoxDecoration(color: kPinkLight, shape: BoxShape.circle),
            child: const Icon(Icons.flag_rounded, size: 36, color: kPrimary),
          ),
          const SizedBox(height: 16),
          const Text('目標を作ろう',
              style: TextStyle(
                  fontSize: 20, fontWeight: FontWeight.w900, color: kText)),
          const SizedBox(height: 6),
          const Text('最初の1歩を、AIと決めよう',
              style: TextStyle(fontSize: 13, color: Colors.black54)),
          const SizedBox(height: 20),
          PillButton(label: '目標を作る', onPressed: startNewGoal),
        ],
      ),
    );
  }

  // 「現在進行中の目標」の、オレンジの帯
  Widget _activeBand(List<Goal> active) {
    return Container(
      width: double.infinity,
      color: kPrimary,
      padding: const EdgeInsets.fromLTRB(16, 12, 0, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('現在進行中の目標',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.bold)),
              ),
              InkWell(
                onTap: () {
                  recordsShowDone.value = false;
                  expandedGoalId.value = null;
                  goHomeTab(3);
                },
                child: const Padding(
                  padding: EdgeInsets.only(right: 16),
                  child: Text('もっと見る >',
                      style: TextStyle(color: Colors.white, fontSize: 11)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 78,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: active.map((g) {
                final label = g.isStarted
                    ? '${g.doneCount}/${g.steps.length} step'
                    : '計画作り中';
                return InkWell(
                  onTap: () => openGoal(g),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    width: 138,
                    margin: const EdgeInsets.only(right: 10),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(g.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: kText)),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(label,
                                style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: kText)),
                            const SizedBox(height: 4),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(3),
                              child: LinearProgressIndicator(
                                value: g.isStarted ? g.progress : 0,
                                minHeight: 4,
                                backgroundColor: const Color(0xFFE0E0E0),
                                color: kPrimary,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _shortcutCard({
    required Widget icon,
    required String text,
    required Widget bottom,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          height: 112,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            boxShadow: const [
              BoxShadow(color: kShadow, blurRadius: 8, offset: Offset(0, 2)),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  icon,
                  const SizedBox(width: 8),
                  Expanded(
                    // デザイン案どおり、この2枚だけは、複数行で表示する
                    child: Text(
                      text,
                      maxLines: 3,
                      softWrap: true,
                      overflow: TextOverflow.visible,
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: kText,
                          height: 1.3),
                    ),
                  ),
                ],
              ),
              bottom,
            ],
          ),
        ),
      ),
    );
  }

  Widget _shortcuts(int doneCount) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          _shortcutCard(
            icon: const Icon(Icons.chat_bubble, size: 30, color: _blue),
            text: 'AIとチャットで\n目標を\n設定をする',
            onTap: startNewGoal,
            bottom: Align(
              alignment: Alignment.centerRight,
              child: ArrowCircle(onTap: startNewGoal),
            ),
          ),
          const SizedBox(width: 12),
          _shortcutCard(
            icon: const Icon(Icons.emoji_events, size: 30, color: _gold),
            text: 'これまでに\n達成した\n目標を見る',
            onTap: () {
              recordsShowDone.value = true;
              expandedGoalId.value = null;
              goHomeTab(3);
            },
            bottom: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('$doneCount',
                    style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: kText)),
                const Padding(
                  padding: EdgeInsets.only(left: 2, bottom: 3),
                  child: Text('件の達成',
                      style: TextStyle(fontSize: 10, color: kText)),
                ),
                const Spacer(),
                ArrowCircle(onTap: () {
                  recordsShowDone.value = true;
                  expandedGoalId.value = null;
                  goHomeTab(3);
                }),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = _currentGoal();
    final active = GoalRepo.goals.where((g) => !g.isCompleted).toList();
    final doneCount = GoalRepo.goals.where((g) => g.isCompleted).length;
    final st = computeStats();

    // ホームの文字は、すべて1行（長いときは「…」で省略）にする。
    // ただし、ショートカットの2枚は、デザイン案どおり複数行にする
    return DefaultTextStyle.merge(
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      softWrap: false,
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          _header(context),
          const SizedBox(height: 12),
          Center(
            child: Wrap(
              spacing: 10,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: [
                _statPill(
                  icon: Icons.local_fire_department,
                  color: _orange,
                  spans: [
                    TextSpan(
                        text: '連続 ',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: _orange)),
                    TextSpan(
                        text: '${st.streak}',
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                            color: _orange)),
                    TextSpan(
                        text: '日',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: _orange)),
                  ],
                ),
                _statPill(
                  icon: Icons.stars,
                  color: _pink,
                  onTap: () => goHomeTab(4),
                  spans: [
                    TextSpan(
                        text: 'Lv ',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: _pink)),
                    TextSpan(
                        text: '${st.level + 1}',
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                            color: _pink)),
                    TextSpan(
                        text: '  ${st.xp}XP',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: _pink)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          current != null ? _mainCard(current) : _emptyCard(),
          if (active.isNotEmpty) ...[
            const SizedBox(height: 18),
            _activeBand(active),
          ],
          const SizedBox(height: 18),
          _shortcuts(doneCount),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

// ============================================================
// ❸ 進行状況の確認
// ============================================================
class RecordsBody extends StatelessWidget {
  final int rev;
  const RecordsBody({super.key, required this.rev});

  Widget _tab(String label, bool selected, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: 118,
        padding: const EdgeInsets.symmetric(vertical: 9),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? kPrimary : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: kPrimary, width: 1.5),
          boxShadow: selected
              ? const [
                  BoxShadow(
                      color: Color(0x33EE5F63),
                      blurRadius: 8,
                      offset: Offset(0, 3)),
                ]
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.bold,
            color: selected ? Colors.white : kPrimary,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: recordsShowDone,
      builder: (context, showDone, _) {
        final goals =
            GoalRepo.goals.where((g) => g.isCompleted == showDone).toList();

        return Column(
          children: [
            // 影でうかせた、上のバナー
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              decoration: const BoxDecoration(
                color: Colors.white,
                boxShadow: [
                  BoxShadow(
                      color: Color(0x1F000000),
                      blurRadius: 10,
                      offset: Offset(0, 4)),
                ],
              ),
              child: Row(
                children: [
                  _tab('進行中の目標', !showDone,
                      () => recordsShowDone.value = false),
                  const SizedBox(width: 10),
                  _tab('達成した目標', showDone,
                      () => recordsShowDone.value = true),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
                children: [
                  if (goals.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 48),
                      child: Text(
                        showDone
                            ? '達成した目標はまだありません。\n全部のstepを達成すると、ここに記録されます。'
                            : '進行中の目標はありません。\n下の「＋」から作りましょう。',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: Colors.black54, height: 1.6),
                      ),
                    )
                  else
                    ...goals.map(
                      (g) => Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: GoalRecordCard(key: ValueKey(g.id), goal: g),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class GoalRecordCard extends StatelessWidget {
  final Goal goal;
  const GoalRecordCard({super.key, required this.goal});

  String _subLine() {
    if (goal.isCompleted && goal.daysTaken != null) {
      return '${goal.steps.length} step を ${goal.daysTaken} 日で達成！';
    }
    final firstLine = goal.note.trim().split('\n').first.trim();
    return firstLine.isEmpty ? '全体通してのメモはありません' : firstLine;
  }

  Widget _dateChip() {
    String md(DateTime d) => '${d.month}/${d.day}';
    final start = md(goal.createdAt);
    final end = goal.deadline == null ? '—' : md(goal.deadline!);
    const style = TextStyle(fontSize: 10, color: kText);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: kPrimary),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(start, style: style),
          const Text('|', style: TextStyle(fontSize: 8, color: kText)),
          Text(end, style: style),
        ],
      ),
    );
  }

  Widget _statusIcon(String status) {
    if (status == '達成') {
      return const Icon(Icons.check_circle, color: kPrimary, size: 22);
    }
    if (status == 'できなかった') {
      return const Icon(Icons.error_outline, color: Colors.orange, size: 22);
    }
    return const Icon(Icons.radio_button_unchecked,
        color: Colors.grey, size: 22);
  }

  Widget _stepRow(int index, Map<String, dynamic> step) {
    final status = (step['status'] ?? '未達成').toString();
    final memo = (step['memo'] ?? '').toString();
    final hint = (step['hint'] ?? '').toString();
    final dateText = stepDateText(step);

    return InkWell(
      onTap: () => openStepTap(goal, step),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: kPinkMid, width: 1.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                StepNo(n: index + 1),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(step['title'].toString(),
                      style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: kText)),
                ),
                if (dateText.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.only(right: 6),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: kPrimary),
                    ),
                    child: Text(dateText,
                        style:
                            const TextStyle(fontSize: 11, color: kPrimary)),
                  ),
                InkWell(
                  onTap: () =>
                      openConsult(goal, focusStep: step['title'].toString()),
                  customBorder: const CircleBorder(),
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(Icons.chat_bubble_outline,
                        size: 18, color: kPrimary),
                  ),
                ),
                _statusIcon(status),
              ],
            ),
            const SizedBox(height: 4),
            if (hint.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text('目印: $hint',
                    style: const TextStyle(fontSize: 11, color: Colors.black54)),
              ),
            Text(
              memo.isNotEmpty
                  ? '一言メモ: $memo'
                  : (status == '未達成' ? 'タップして記録する' : 'タップして振り返る'),
              style: const TextStyle(fontSize: 11, color: Colors.black54),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: expandedGoalId,
      builder: (context, openId, _) {
        final open = openId == goal.id;
        return SoftCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                onTap: () => expandedGoalId.value = open ? null : goal.id,
                borderRadius: BorderRadius.circular(12),
                child: Row(
                  children: [
                    SizedBox(
                      width: 56,
                      child: goal.isStarted
                          ? Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('${goal.doneCount}/${goal.steps.length}',
                                    style: const TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w900,
                                        color: kPrimary)),
                                const Text('step',
                                    style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: kPrimary)),
                              ],
                            )
                          : const Text('計画作り中',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: kPrimary)),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(goal.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: kText)),
                          const SizedBox(height: 2),
                          Text(_subLine(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 11, color: Colors.black87)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      width: 26,
                      height: 26,
                      decoration: const BoxDecoration(
                          color: kPrimary, shape: BoxShape.circle),
                      child: Icon(
                        open ? Icons.expand_less : Icons.chevron_right,
                        color: Colors.white,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 8),
                    _dateChip(),
                  ],
                ),
              ),
              if (open) ...[
                const SizedBox(height: 12),
                if (goal.steps.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 8),
                    child: Text('まだ計画がありません。AIと一緒に作りましょう。',
                        style: TextStyle(color: Colors.black54)),
                  )
                else
                  ...List.generate(
                    goal.steps.length,
                    (i) => _stepRow(i, goal.steps[i]),
                  ),
                const Divider(color: kPrimary),
                const Text('全体通してのメモ',
                    style:
                        TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text(
                  goal.note.isEmpty ? '（なし）' : goal.note,
                  style: const TextStyle(
                      fontSize: 13, color: Colors.black87, height: 1.5),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => openChat(goal),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: kPrimary,
                          side: const BorderSide(color: kPrimary),
                          shape: const StadiumBorder(),
                        ),
                        child: Text(goal.steps.isEmpty
                            ? 'AIと計画を作る'
                            : 'AIと計画を調整する'),
                      ),
                    ),
                    TextButton(
                      onPressed: () => confirmDeleteGoal(context, goal),
                      child: const Text('削除',
                          style: TextStyle(color: Colors.grey)),
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

// ============================================================
// マイページ
// ============================================================
class ProfileBody extends StatefulWidget {
  final int rev;
  // true = 実績（レベル・カレンダー・バッジ）、false = プロフィール設定
  final bool achievements;
  const ProfileBody({super.key, required this.rev, this.achievements = false});

  @override
  State<ProfileBody> createState() => _ProfileBodyState();
}

class _ProfileBodyState extends State<ProfileBody> {
  late final TextEditingController _nameController;
  late final TextEditingController _aboutController;
  late final TextEditingController _aiNameController;
  late final TextEditingController _ageController;
  late final TextEditingController _traitNoteController;
  late final TextEditingController _toneNoteController;

  static const List<String> _aiNameOptions = ['ミチ', 'ステラ', 'ポコ', 'ハル', 'ノア'];
  static const List<String> _statuses = ['学生', '社会人', 'その他'];
  static const List<String> _traitOptions = [
    '心配性',
    '三日坊主になりがち',
    'コツコツ型',
    '完璧主義',
    '人見知り',
    '気分にムラがある',
    'マイペース',
  ];
  static const List<String> _toneOptions = [
    'やさしく',
    '元気に',
    '落ち着いて',
    '先生みたいに',
    '友達みたいに',
  ];

  Persona get _p => PersonaRepo.persona;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: _p.nickname);
    _aboutController = TextEditingController(text: _p.about);
    _aiNameController = TextEditingController(text: _p.aiName);
    _ageController = TextEditingController(text: _p.age);
    _traitNoteController = TextEditingController(text: _p.traitNote);
    _toneNoteController = TextEditingController(text: _p.toneNote);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _aboutController.dispose();
    _aiNameController.dispose();
    _ageController.dispose();
    _traitNoteController.dispose();
    _toneNoteController.dispose();
    super.dispose();
  }

  // 変更して、すぐ保存する
  void _changed(VoidCallback change) {
    setState(change);
    PersonaRepo.save();
  }

  Widget _stat(String value, String label) {
    return Expanded(
      child: SoftCard(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        child: Column(
          children: [
            Text(value,
                style: const TextStyle(
                    fontSize: 24, fontWeight: FontWeight.w900, color: kPrimary)),
            const SizedBox(height: 2),
            Text(label,
                style: const TextStyle(fontSize: 11, color: Colors.black54)),
          ],
        ),
      ),
    );
  }

  Widget _levelCard(StepStats st) {
    final lv = st.level;
    final isMax = lv >= kLevelXp.length - 1;
    final cur = kLevelXp[lv];
    final next = isMax ? cur : kLevelXp[lv + 1];
    final ratio = isMax ? 1.0 : (st.xp - cur) / (next - cur);

    return SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                    color: kPrimary, shape: BoxShape.circle),
                child: Text('Lv${lv + 1}',
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        fontSize: 16)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(kLevelNames[lv],
                        style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                            color: kText)),
                    Text('合計 ${st.xp} XP',
                        style: const TextStyle(
                            fontSize: 12, color: Colors.black54)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: ratio.clamp(0.0, 1.0).toDouble(),
              minHeight: 10,
              backgroundColor: const Color(0xFFE0E0E0),
              color: kPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(isMax ? '最高レベルです！' : '次のレベルまで あと ${next - st.xp} XP',
              style: const TextStyle(fontSize: 12, color: Colors.black54)),
          const SizedBox(height: 8),
          const Text(
            'XPのもらい方: stepを達成 +10 ／ できなかった日も記録 +3 ／ 立ち直って達成 +5 ／ 目標を達成 +50',
            style: TextStyle(fontSize: 11, color: Colors.black45, height: 1.5),
          ),
        ],
      ),
    );
  }

  Widget _heatmap(StepStats st) {
    final today = dateOnly(DateTime.now());
    final sunday =
        DateTime(today.year, today.month, today.day - (today.weekday % 7));
    final first = DateTime(sunday.year, sunday.month, sunday.day - 28);
    const labels = ['日', '月', '火', '水', '木', '金', '土'];

    Color colorFor(int done, int miss) {
      if (done >= 3) return kPrimary;
      if (done == 2) return const Color(0xFFF08A8D);
      if (done == 1) return kPinkMid;
      if (miss > 0) return const Color(0xFFFFE9C7);
      return const Color(0xFFF3ECEC);
    }

    final List<Widget> rows = [
      Row(
        children: labels
            .map((l) => Expanded(
                  child: Center(
                    child: Text(l,
                        style: const TextStyle(
                            fontSize: 11, color: Colors.black45)),
                  ),
                ))
            .toList(),
      ),
    ];
    for (var w = 0; w < 5; w++) {
      rows.add(
        Row(
          children: List.generate(7, (d) {
            final day = DateTime(first.year, first.month, first.day + w * 7 + d);
            final future = day.isAfter(today);
            final key = isoDate(day);
            final done = st.doneByDay[key] ?? 0;
            final miss = st.missByDay[key] ?? 0;
            final isToday = day == today;
            return Expanded(
              child: AspectRatio(
                aspectRatio: 1,
                child: Container(
                  margin: const EdgeInsets.all(2),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: future ? Colors.transparent : colorFor(done, miss),
                    borderRadius: BorderRadius.circular(6),
                    border:
                        isToday ? Border.all(color: kPrimary, width: 2) : null,
                  ),
                  child: future
                      ? null
                      : Text('${day.day}',
                          style: TextStyle(
                              fontSize: 10,
                              color:
                                  done >= 2 ? Colors.white : Colors.black45)),
                ),
              ),
            );
          }),
        ),
      );
    }

    Widget legendBox(Color c) => Container(
          width: 12,
          height: 12,
          margin: const EdgeInsets.symmetric(horizontal: 2),
          decoration:
              BoxDecoration(color: c, borderRadius: BorderRadius.circular(3)),
        );

    return SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('活動カレンダー（直近5週間）',
              style: TextStyle(
                  fontSize: 15, fontWeight: FontWeight.bold, color: kText)),
          const SizedBox(height: 10),
          ...rows,
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              legendBox(const Color(0xFFFFE9C7)),
              const Text('記録だけ  ',
                  style: TextStyle(fontSize: 11, color: Colors.black45)),
              const Text('少',
                  style: TextStyle(fontSize: 11, color: Colors.black45)),
              legendBox(const Color(0xFFF3ECEC)),
              legendBox(kPinkMid),
              legendBox(const Color(0xFFF08A8D)),
              legendBox(kPrimary),
              const Text('多',
                  style: TextStyle(fontSize: 11, color: Colors.black45)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _badgeCell(BadgeFamily f, StepStats st) {
    final tier = f.tierOf(st);
    final value = f.value(st);
    final isMax = tier >= f.thresholds.length;
    final label = isMax ? '最高ランク！' : '$value/${f.thresholds[tier]}${f.unit}';
    return Column(
      mainAxisAlignment: MainAxisAlignment.start,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            BadgeMedal(tier: tier, icon: f.icon, size: 54),
            if (tier > 0)
              Positioned(
                right: -8,
                bottom: -2,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: tierAccent(tier)),
                  ),
                  child: Text(kTierNames[tier],
                      style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: tierAccent(tier))),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(f.name,
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: tier > 0 ? kText : Colors.black38)),
        Text(label,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 10, color: Colors.black45)),
      ],
    );
  }

  Widget _badges(StepStats st) {
    var earned = 0;
    for (final f in kBadgeFamilies) {
      earned += f.tierOf(st);
    }
    final total = kBadgeFamilies.length * 4;
    return SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text('バッジ',
                    style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: kText)),
              ),
              Text('$earned / $total',
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: kPrimary)),
            ],
          ),
          const SizedBox(height: 4),
          const Text('続けるほど、銅 → 銀 → 金 → ダイヤと、豪華になります',
              style: TextStyle(fontSize: 11, color: Colors.black54)),
          const SizedBox(height: 12),
          GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 3,
            childAspectRatio: 0.8,
            mainAxisSpacing: 10,
            crossAxisSpacing: 8,
            children: kBadgeFamilies.map((f) => _badgeCell(f, st)).toList(),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: openBadgeDemo,
              child: const Text('バッジのデモ（発表用）',
                  style: TextStyle(
                      color: kPrimary, fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _noteField(TextEditingController c, String hint,
      void Function(String) onChanged) {
    return TextField(
      controller: c,
      onChanged: onChanged,
      maxLines: 3,
      minLines: 1,
      decoration: InputDecoration(
        hintText: hint,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        border: pillBorder(16),
        enabledBorder: pillBorder(16),
        focusedBorder: pillBorder(16),
      ),
    );
  }

  // 初期設定を、もう一度やり直す
  Future<void> _replayOnboarding() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => OnboardingScreen(
          onFinish: () async {
            navigatorKey.currentState?.pop();
          },
        ),
      ),
    );
    if (!mounted) return;
    setState(() {
      _nameController.text = _p.nickname;
      _ageController.text = _p.age;
      _traitNoteController.text = _p.traitNote;
      _toneNoteController.text = _p.toneNote;
      _aboutController.text = _p.about;
    });
  }

  Widget _section(String title, Widget child) {
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: const TextStyle(
                  fontSize: 13, fontWeight: FontWeight.bold, color: kPrimary)),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }

  Widget _choiceChips(
      List<String> options, String selected, void Function(String) onPick) {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: options.map((o) {
        final on = selected == o;
        return ChoiceChip(
          label: Text(o),
          selected: on,
          showCheckmark: false,
          selectedColor: kPinkLight,
          backgroundColor: Colors.white,
          side: BorderSide(color: on ? kPrimary : kPinkMid),
          labelStyle: TextStyle(
            fontSize: 13,
            color: on ? kPrimary : kText,
            fontWeight: on ? FontWeight.bold : FontWeight.normal,
          ),
          onSelected: (_) => onPick(on ? '' : o),
        );
      }).toList(),
    );
  }

  Widget _traitChips() {
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: _traitOptions.map((o) {
        final on = _p.traits.contains(o);
        return FilterChip(
          label: Text(o),
          selected: on,
          showCheckmark: false,
          selectedColor: kPinkLight,
          backgroundColor: Colors.white,
          side: BorderSide(color: on ? kPrimary : kPinkMid),
          labelStyle: TextStyle(
            fontSize: 13,
            color: on ? kPrimary : kText,
            fontWeight: on ? FontWeight.bold : FontWeight.normal,
          ),
          onSelected: (v) => _changed(() {
            if (v) {
              if (!_p.traits.contains(o)) _p.traits.add(o);
            } else {
              _p.traits.remove(o);
            }
          }),
        );
      }).toList(),
    );
  }

  Future<void> _confirmClear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('すべてのデータを削除しますか？'),
        content: const Text('目標・会話・記録が、すべて消えます（プロフィールは残ります）。元に戻せません。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('やめる'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('削除する'),
          ),
        ],
      ),
    );
    if (ok == true) {
      expandedGoalId.value = null;
      await GoalRepo.clearAll();
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = GoalRepo.goals.where((g) => !g.isCompleted).length;
    final done = GoalRepo.goals.where((g) => g.isCompleted).length;
    var steps = 0;
    for (final g in GoalRepo.goals) {
      steps += g.doneCount;
    }
    final name = _p.nickname.trim();
    final stats = computeStats();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
      children: [
        Text(widget.achievements ? '実績' : 'プロフィール設定',
            style: const TextStyle(
                fontSize: 28, fontWeight: FontWeight.w900, color: kPrimary)),
        const SizedBox(height: 16),
        if (!widget.achievements)
        SoftCard(
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                    color: kPrimary, shape: BoxShape.circle),
                child: name.isEmpty
                    ? const Icon(Icons.person, color: Colors.white, size: 30)
                    : Text(String.fromCharCode(name.runes.first),
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 24,
                            fontWeight: FontWeight.bold)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name.isEmpty ? 'ゲスト' : name,
                        style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: kText)),
                    const SizedBox(height: 2),
                    Text('あなたのことを教えると、${aiName}が合わせてくれます',
                        style: TextStyle(fontSize: 11, color: Colors.black54)),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (widget.achievements) ...[
        const SizedBox(height: 12),
        _levelCard(stats),
        const SizedBox(height: 12),
        Row(
          children: [
            _stat('$active', '進行中'),
            const SizedBox(width: 8),
            _stat('$done', '達成した目標'),
            const SizedBox(width: 8),
            _stat('$steps', '達成したstep'),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            _stat('${stats.streak}日', '連続日数'),
            const SizedBox(width: 8),
            _stat('${stats.bestStreak}日', '最長連続'),
            const SizedBox(width: 8),
            _stat('${stats.retries}回', '立ち直り'),
          ],
        ),
        const SizedBox(height: 12),
        _heatmap(stats),
        const SizedBox(height: 12),
        _badges(stats),
        const SizedBox(height: 12),
        ],
        if (!widget.achievements) ...[
        const SizedBox(height: 12),
        SoftCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${aiName}に伝えるプロフィール',
                  style: TextStyle(
                      fontSize: 15, fontWeight: FontWeight.bold, color: kText)),
              const SizedBox(height: 2),
              const Text('入力すると、自動で保存されます。空のままでもOKです。',
                  style: TextStyle(fontSize: 11, color: Colors.black54)),
              _section(
                'AIの名前（好きな名前をつけてね）',
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _aiNameController,
                      onChanged: (v) {
                        _p.aiName = v;
                        PersonaRepo.save();
                        setState(() {});
                      },
                      decoration: InputDecoration(
                        hintText: 'ミチ',
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        border: pillBorder(24),
                        enabledBorder: pillBorder(24),
                        focusedBorder: pillBorder(24),
                      ),
                    ),
                    const SizedBox(height: 8),
                    _choiceChips(
                      _aiNameOptions,
                      _p.aiName,
                      (v) => _changed(() {
                        _p.aiName = v.isEmpty ? 'ミチ' : v;
                        _aiNameController.text = _p.aiName;
                      }),
                    ),
                  ],
                ),
              ),
              _section(
                '呼び名',
                TextField(
                  controller: _nameController,
                  onChanged: (v) {
                    _p.nickname = v;
                    PersonaRepo.save();
                    setState(() {});
                  },
                  decoration: InputDecoration(
                    hintText: '${aiName}に呼ばれたい名前',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    border: pillBorder(24),
                    enabledBorder: pillBorder(24),
                    focusedBorder: pillBorder(24),
                  ),
                ),
              ),
              _section(
                '年齢',
                TextField(
                  controller: _ageController,
                  keyboardType: TextInputType.number,
                  onChanged: (v) {
                    _p.age = toHalfWidthDigits(v);
                    PersonaRepo.save();
                  },
                  decoration: InputDecoration(
                    hintText: '例: 20（全角でもOK）',
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                    border: pillBorder(24),
                    enabledBorder: pillBorder(24),
                    focusedBorder: pillBorder(24),
                  ),
                ),
              ),
              _section(
                '立場',
                _choiceChips(_statuses, _p.status,
                    (v) => _changed(() => _p.status = v)),
              ),
              _section(
                '性格・傾向（いくつでも）',
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _traitChips(),
                    const SizedBox(height: 8),
                    _noteField(_traitNoteController, '性格について、自由記入', (v) {
                      _p.traitNote = v;
                      PersonaRepo.save();
                    }),
                  ],
                ),
              ),
              _section(
                '${aiName}の話し方',
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _choiceChips(_toneOptions, _p.tone,
                        (v) => _changed(() => _p.tone = v)),
                    const SizedBox(height: 8),
                    _noteField(_toneNoteController, '話し方について、自由記入', (v) {
                      _p.toneNote = v;
                      PersonaRepo.save();
                    }),
                  ],
                ),
              ),
              _section(
                '自分について（自由記入）',
                TextField(
                  controller: _aboutController,
                  onChanged: (v) {
                    _p.about = v;
                    PersonaRepo.save();
                  },
                  maxLines: 5,
                  minLines: 3,
                  decoration: InputDecoration(
                    hintText: '例: 人見知りで、新しい人に話しかけるのが苦手',
                    isDense: true,
                    contentPadding: const EdgeInsets.all(14),
                    border: pillBorder(16),
                    enabledBorder: pillBorder(16),
                    focusedBorder: pillBorder(16),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        TextButton(
          onPressed: _replayOnboarding,
          child: const Text('初期設定をやり直す',
              style:
                  TextStyle(color: kPrimary, fontWeight: FontWeight.bold)),
        ),
        TextButton(
          onPressed: openBadgeDemo,
          child: const Text('バッジのデモ（発表用）',
              style:
                  TextStyle(color: kPrimary, fontWeight: FontWeight.bold)),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: _confirmClear,
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.grey[700],
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: const StadiumBorder(),
          ),
          child: const Text('すべての目標データを削除'),
        ),
        ],
      ],
    );
  }
}

// ============================================================
// ❷ 目標設定
// ============================================================
class NewGoalScreen extends StatefulWidget {
  const NewGoalScreen({super.key});

  @override
  State<NewGoalScreen> createState() => _NewGoalScreenState();
}

class _NewGoalScreenState extends State<NewGoalScreen> {
  final _goalController = TextEditingController();
  final _noteController = TextEditingController();
  final ScrollController _scroll = ScrollController();
  bool _noDeadline = false;
  DateTime _deadline = dateOnly(DateTime.now()).add(const Duration(days: 30));
  String _time = '';
  String _exp = '';
  String _pace = '';

  // どこまで見せたか
  // 0 = 目標だけ、1 = いつまでに、2 = 1日に使える時間、3 = 経験、4 = ペース、5 = 自由記入とボタン
  int _stage = 0;

  static const List<String> _timeOptions = ['15分', '30分', '1時間', '2時間以上'];
  static const List<String> _expOptions = ['初めて', '少しある', '慣れている'];
  static const List<String> _paceOptions = ['ゆっくり', '普通', '集中して'];

  @override
  void dispose() {
    _goalController.dispose();
    _noteController.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // 次の入力欄を、ふわっと見せる
  void _advance(int stage) {
    if (_stage >= stage) return;
    setState(() => _stage = stage);
    Future.delayed(const Duration(milliseconds: 400), () {
      if (mounted && _scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Widget _reveal(int stage, Widget child) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOut,
      alignment: Alignment.topCenter,
      child: _stage >= stage
          ? _FadeSlideIn(child: child)
          : const SizedBox(width: double.infinity),
    );
  }

  Widget _chipGroup(int stage, String title, List<String> options,
      String selected, void Function(String) onPick) {
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title,
                    style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: kPrimary)),
              ),
              if (_stage == stage)
                TextButton(
                  onPressed: () => _advance(stage + 1),
                  child: const Text('スキップ',
                      style: TextStyle(fontSize: 13, color: Colors.black45)),
                ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: options.map((o) {
              final on = selected == o;
              return ChoiceChip(
                label: Text(o),
                selected: on,
                showCheckmark: false,
                selectedColor: kPinkLight,
                backgroundColor: Colors.white,
                side: BorderSide(color: on ? kPrimary : kPinkMid),
                labelStyle: TextStyle(
                  fontSize: 14,
                  color: on ? kPrimary : kText,
                  fontWeight: on ? FontWeight.bold : FontWeight.normal,
                ),
                onSelected: (_) {
                  setState(() => onPick(on ? '' : o));
                  if (!on) _advance(stage + 1);
                },
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  // 選んだ条件と自由記入を、1つのメモにまとめる（AIが読む）
  String _composeNote() {
    final lines = <String>[];
    if (_time.isNotEmpty) lines.add('1日に使える時間: $_time');
    if (_exp.isNotEmpty) lines.add('経験: $_exp');
    if (_pace.isNotEmpty) lines.add('ペース: $_pace');
    final free = _noteController.text.trim();
    if (free.isNotEmpty) lines.add(free);
    return lines.join('\n');
  }

  Future<void> _pickDate() async {
    final today = dateOnly(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: _deadline.isBefore(today) ? today : _deadline,
      firstDate: today,
      lastDate: today.add(const Duration(days: 3650)),
      locale: const Locale('ja', 'JP'),
      helpText: '期限を選んでください',
      cancelText: 'キャンセル',
      confirmText: '決定',
    );
    if (picked != null) {
      setState(() => _deadline = dateOnly(picked));
      _advance(2);
    }
  }

  Future<void> _create() async {
    final title = _goalController.text.trim();
    if (title.isEmpty) return;

    final goal = Goal(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      title: title,
      deadline: _noDeadline ? null : _deadline,
      note: _composeNote(),
    );
    await GoalRepo.add(goal);
    if (!mounted) return;
    Navigator.pop(context, goal);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(),
      bottomNavigationBar: const AppBottomBar(),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('達成したい目標',
                    style: TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w900,
                        color: kPrimary)),
                const SizedBox(height: 16),
                // ① 目標
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(32),
                    border: Border.all(color: kPrimary, width: 1.5),
                  ),
                  child: Row(
                    children: [
                      const Text('目標',
                          style: TextStyle(
                              color: kPrimary, fontWeight: FontWeight.bold)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: _goalController,
                          maxLines: 2,
                          minLines: 1,
                          onChanged: (v) {
                            if (v.trim().isNotEmpty) _advance(1);
                          },
                          decoration: const InputDecoration(
                            hintText: '例: デスクトップPCを買うためにお金を貯めたい',
                            border: InputBorder.none,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(12, 6, 12, 0),
                  child: Text(
                    '具体的に書くほど、具体的な計画になります。（例: ○○のための××を作りたい）',
                    style: TextStyle(fontSize: 11, color: Colors.black54),
                  ),
                ),
                // ② いつまでに
                _reveal(
                  1,
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 22),
                      Row(
                        children: [
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text('期限',
                                style: TextStyle(
                                    color: kPrimary,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15)),
                          ),
                          const Text('無期限',
                              style: TextStyle(
                                  color: kPrimary,
                                  fontWeight: FontWeight.bold)),
                          Switch(
                            value: _noDeadline,
                            activeColor: kPrimary,
                            onChanged: (v) {
                              setState(() => _noDeadline = v);
                              _advance(2);
                            },
                          ),
                        ],
                      ),
                      InkWell(
                        onTap: _noDeadline ? null : _pickDate,
                        borderRadius: BorderRadius.circular(32),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(32),
                            border: Border.all(
                                color: _noDeadline ? kPinkMid : kPrimary,
                                width: 1.5),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.calendar_month,
                                  color: _noDeadline ? kPinkMid : kPrimary),
                              const SizedBox(width: 12),
                              Text(
                                _noDeadline ? '期限なし' : fullDate(_deadline),
                                style: TextStyle(
                                    fontSize: 16,
                                    color: _noDeadline ? Colors.grey : kText),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_stage < 2)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: () => _advance(2),
                            child: const Text('この期限でOK  ›',
                                style: TextStyle(
                                    color: kPrimary,
                                    fontWeight: FontWeight.bold)),
                          ),
                        ),
                    ],
                  ),
                ),
                // ③ 1日に使える時間
                _reveal(
                  2,
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 18),
                      const Text('条件（選ぶだけでOK）',
                          style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: kText)),
                      _chipGroup(2, '1日に使える時間', _timeOptions, _time,
                          (v) => _time = v),
                    ],
                  ),
                ),
                // ④ 経験
                _reveal(3, _chipGroup(3, '経験', _expOptions, _exp, (v) => _exp = v)),
                // ⑤ ペース
                _reveal(4,
                    _chipGroup(4, 'ペース', _paceOptions, _pace, (v) => _pace = v)),
                // ⑥ 自由記入 と ボタン
                _reveal(
                  5,
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: 24),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: kPrimary, width: 1.5),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text('自由記入',
                                style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold)),
                            TextField(
                              controller: _noteController,
                              maxLines: 7,
                              minLines: 4,
                              decoration: const InputDecoration(
                                hintText: '・学生で収入がない\n・毎月1万円ずつ貯めたい',
                                border: InputBorder.none,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
                      PillButton(label: 'AIと計画を相談する', onPressed: _create),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// 入力欄が、下からふわっと現れる
class _FadeSlideIn extends StatelessWidget {
  final Widget child;
  const _FadeSlideIn({required this.child});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOut,
      builder: (context, v, c) => Opacity(
        opacity: v,
        child: Transform.translate(offset: Offset(0, 14 * (1 - v)), child: c),
      ),
      child: child,
    );
  }
}

// ============================================================
// ❺ チャット（今回は色と見た目だけ）
// ============================================================
class ChatPlanScreen extends StatefulWidget {
  final Goal goal;
  final bool startInConsult;
  final String? focusStep;
  const ChatPlanScreen({
    super.key,
    required this.goal,
    this.startInConsult = false,
    this.focusStep,
  });

  @override
  State<ChatPlanScreen> createState() => _ChatPlanScreenState();
}

class _ChatPlanScreenState extends State<ChatPlanScreen> {
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  bool _isLoading = false;
  bool _focusGreeted = false;
  late bool _consultMode;

  static const String _startOption = 'この案で決定';
  static const String _adjustOption = 'もう少し相談して調整する';

  // ユーザー側のワンタップ返信
  static const List<String> _consultChips = [
    'やる気が出ない',
    'やり方が分からない',
    '時間が足りない',
    '不安がある',
    '難しすぎる',
  ];
  static const List<String> _planChips = [
    '別の案を考える',
    'stepを3つにする',
    'stepを5つにする',
    'stepを7つにする',
    'もっと具体的にする',
    'もう少し挑戦的にする',
    'もっと簡単にする',
  ];

  Goal get _goal => widget.goal;
  List<Map<String, dynamic>> get _messages =>
      _consultMode ? _goal.consultMessages : _goal.messages;

  @override
  void initState() {
    super.initState();
    _consultMode = widget.startInConsult;
    _prepareCurrentMode();
  }

  // 今のモードの会話を、始められる状態にする
  void _prepareCurrentMode() {
    if (_consultMode) {
      final name = PersonaRepo.persona.nickname.trim();
      final who = name.isEmpty ? '' : '${name}さん、';
      if (widget.focusStep != null && !_focusGreeted) {
        _focusGreeted = true;
        _goal.consultMessages.add({
          'sender': 'ai',
          'text':
              '${who}Step「${widget.focusStep}」について、気になっていることを教えてください。下のボタンから選んでもOKです。',
          'options': [],
        });
        GoalRepo.save();
      } else if (_goal.consultMessages.isEmpty) {
        _goal.consultMessages.add({
          'sender': 'ai',
          'text': '${who}どんなことで困っていますか？ 気持ちのことでも、やり方のことでも、何でも話してください。',
          'options': [],
        });
        GoalRepo.save();
      }
      _scrollToBottom();
      return;
    }

    if (_goal.messages.isEmpty) {
      _sendInitialMessage();
    } else {
      // 前回、返事を受け取る前に閉じてしまった場合の手当て
      if (_goal.messages.last['sender'] == 'user') {
        _goal.messages.add({
          'sender': 'ai',
          'text': '前回の返事を受け取れませんでした。もう一度送ってください。',
          'options': [],
        });
        GoalRepo.save();
      }
      _scrollToBottom();
    }
  }

  void _setMode(bool consult) {
    if (_consultMode == consult) return;
    setState(() {
      _consultMode = consult;
    });
    _prepareCurrentMode();
  }

  Future<void> _sendInitialMessage() async {
    setState(() {
      _goal.messages.add({'sender': 'user', 'text': '目標: ${_goal.title}'});
      _isLoading = true;
    });
    await GoalRepo.save();
    _scrollToBottom();

    await _fetchAIResponse(_goal.title, <Map<String, dynamic>>[]);
  }

  Future<void> _sendMessage(String text) async {
    if (text.trim().isEmpty) return;

    if (_consultMode) {
      await _sendConsult(text);
      return;
    }

    // 「この計画でスタートする」は、サーバーに送らず次の画面へ
    if ((text == _startOption || text == 'この計画でスタートする') &&
        _goal.steps.isNotEmpty) {
      _goal.confirmed = true;
      await GoalRepo.save();
      await GoalRepo.setCurrent(_goal.id);
      if (mounted) Navigator.pop(context, 'start');
      return;
    }

    // 「調整する」は、AIを待たずにすぐ案内を出す
    if (text == _adjustOption && _goal.steps.isNotEmpty) {
      setState(() {
        _goal.messages.add({'sender': 'user', 'text': text});
        _goal.messages.add({
          'sender': 'ai',
          'text':
              'どこをどう変えたいですか？\n例：「4と5の間をもう少し細かくしたい」「3番目を2つに分けたい」\n下の入力欄に書くか、下のボタンから選んでください。',
          'options': [],
        });
      });
      await GoalRepo.save();
      _scrollToBottom();
      return;
    }

    final historyToSend = _goal.messages
        .map((m) => {'sender': m['sender'], 'text': m['text']})
        .toList();

    setState(() {
      _goal.messages.add({'sender': 'user', 'text': text});
      _inputController.clear();
      _isLoading = true;
    });
    await GoalRepo.save();
    _scrollToBottom();

    await _fetchAIResponse(text, historyToSend);
  }

  // ---------- 相談モード ----------
  Future<void> _sendConsult(String text) async {
    final history = _goal.consultMessages
        .map((m) => {'sender': m['sender'], 'text': m['text']})
        .toList();

    setState(() {
      _goal.consultMessages.add({'sender': 'user', 'text': text});
      _inputController.clear();
      _isLoading = true;
    });
    await GoalRepo.save();
    _scrollToBottom();

    try {
      final response = await postApi(
        Uri.parse('$apiBase/api/generate-steps'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'mode': 'consult',
          'goal': _goal.title,
          'detail': text,
          'history': history,
          'stepsDetail': _goal.steps
              .map((s) => {
                    'title': s['title'],
                    'status': s['status'],
                    'memo': s['memo'] ?? '',
                  })
              .toList(),
          'focusStep': widget.focusStep,
          'deadline': _goal.deadline == null ? null : isoDate(_goal.deadline!),
          'today': isoDate(DateTime.now()),
          'note': _goal.note,
          'persona': PersonaRepo.toServerJson(),
        }),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        _goal.consultMessages.add({
          'sender': 'ai',
          'text': (data['result'] ?? '').toString(),
          'options': [],
        });
      } else {
        _goal.consultMessages.add({
          'sender': 'ai',
          'text': 'エラーが発生しました (${response.statusCode})',
          'options': [],
        });
      }
    } catch (e) {
      _goal.consultMessages.add({
        'sender': 'ai',
        'text': 'サーバーに接続できませんでした。サーバーが起動しているか確認してください。',
        'options': [],
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
      await GoalRepo.save();
      _scrollToBottom();
    }
  }

  // ---------- 計画づくりモード ----------
  Future<void> _fetchAIResponse(
    String userInput,
    List<Map<String, dynamic>> history,
  ) async {
    try {
      final response = await postApi(
        Uri.parse('$apiBase/api/generate-steps'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'goal': _goal.title,
          'detail': userInput,
          'history': history,
          'currentSteps': _goal.steps.map((s) => s['title']).toList(),
          'deadline': _goal.deadline == null ? null : isoDate(_goal.deadline!),
          'today': isoDate(DateTime.now()),
          'note': _goal.note,
          'persona': PersonaRepo.toServerJson(),
        }),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        final String aiResult = (data['result'] ?? '').toString();
        final List<dynamic> rawOptions =
            data['options'] is List ? data['options'] : [];
        final bool isFinal = data['isFinal'] == true;

        final List<Map<String, dynamic>> planForBubble = [];
        if (isFinal) {
          final newSteps = _extractSteps(data['steps'], aiResult);
          if (newSteps.isNotEmpty) {
            _goal.steps = newSteps;
            for (final st in newSteps) {
              planForBubble.add({
                'title': st['title'],
                'start': st['start'],
                'end': st['end'],
                'hint': st['hint'],
              });
            }
          }
        }

        _goal.messages.add({
          'sender': 'ai',
          'text': aiResult,
          'options': rawOptions,
          if (planForBubble.isNotEmpty) 'steps': planForBubble,
          if (planForBubble.isNotEmpty) 'intro': (data['intro'] ?? '').toString(),
          if (planForBubble.isNotEmpty) 'outro': (data['outro'] ?? '').toString(),
        });
      } else {
        _goal.messages.add({
          'sender': 'ai',
          'text': 'エラーが発生しました (${response.statusCode})',
          'options': [],
        });
      }
    } catch (e) {
      _goal.messages.add({
        'sender': 'ai',
        'text': 'サーバーに接続できませんでした。サーバーが起動しているか確認してください。\n$e',
        'options': [],
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
      await GoalRepo.save();
      _scrollToBottom();
    }
  }

  Map<String, dynamic>? _oldStep(String title) {
    for (final s in _goal.steps) {
      if (s['title'] == title) return s;
    }
    return null;
  }

  // AIが返したstepsを使う。同じタスクなら、達成状況・メモ・感想を引き継ぐ
  List<Map<String, dynamic>> _extractSteps(dynamic rawSteps, String text) {
    final List<Map<String, dynamic>> result = [];

    Map<String, dynamic> build(
        String title, dynamic start, dynamic end, dynamic hint) {
      final old = _oldStep(title);
      final newHint = (hint ?? '').toString();
      return {
        'id': result.length + 1,
        'title': title,
        'status': old == null ? '未達成' : (old['status'] ?? '未達成'),
        'memo': old == null ? '' : (old['memo'] ?? ''),
        'recordedAt': old == null ? null : old['recordedAt'],
        'feedback': old == null ? '' : (old['feedback'] ?? ''),
        'hint': newHint.isNotEmpty ? newHint : (old == null ? '' : (old['hint'] ?? '')),
        'start': start,
        'end': end,
      };
    }

    if (rawSteps is List) {
      for (final s in rawSteps) {
        if (s is Map && s['title'] != null) {
          result.add(build(
              s['title'].toString(), s['start'], s['end'], s['hint']));
        }
      }
    }

    if (result.isEmpty) {
      final reg = RegExp(r'^\s*[1-9][\.．]\s*(.+)$', multiLine: true);
      for (final m in reg.allMatches(text)) {
        result.add(build(m.group(1)!.trim(), null, null, null));
      }
    }
    return result;
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  // ---------- 見た目 ----------
  Widget _modeTab(String label, bool selected, VoidCallback onTap) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? kPrimary : Colors.transparent,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: selected ? Colors.white : kPrimary,
            ),
          ),
        ),
      ),
    );
  }

  Widget _modeToggle() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 6, 28, 10),
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: kPinkMid),
        ),
        child: Row(
          children: [
            _modeTab('計画づくり', !_consultMode, () => _setMode(false)),
            _modeTab('相談する', _consultMode, () => _setMode(true)),
          ],
        ),
      ),
    );
  }

  Widget _quickReplies() {
    final List<Widget> items = [];

    Widget chip(String label, String text, {bool primary = false}) {
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ActionChip(
          label: Text(label,
              style: TextStyle(
                  fontSize: 12,
                  color: primary ? Colors.white : kPrimary,
                  fontWeight: FontWeight.bold)),
          backgroundColor: primary ? kPrimary : Colors.white,
          side: const BorderSide(color: kPrimary),
          onPressed: _isLoading ? null : () => _sendMessage(text),
        ),
      );
    }

    if (_consultMode) {
      for (final c in _consultChips) {
        items.add(chip(c, c));
      }
    } else if (_goal.steps.isNotEmpty) {
      items.add(chip('この案で決定', _startOption, primary: true));
      for (final c in _planChips) {
        items.add(chip(c, c));
      }
    } else {
      // 案がまだないとき（作るのに失敗したときなど）
      items.add(chip('計画を作ってもらう', '計画を確定してスケジュールを作成する'));
    }

    return SizedBox(
      height: 52,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
        children: items,
      ),
    );
  }

  Widget _optionButton(String optText) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: OutlinedButton(
        onPressed: _isLoading ? null : () => _sendMessage(optText),
        style: OutlinedButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: kPrimary,
          side: const BorderSide(color: kPrimary),
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
          shape: const StadiumBorder(),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                optText,
                textAlign: TextAlign.center,
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
            ),
            const Icon(Icons.chevron_right, size: 18),
          ],
        ),
      ),
    );
  }

  // 「他のstep案を考える」と「この案で決定」を、横に並べる
  Widget _planButtons() {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton(
            onPressed: _isLoading ? null : () => _sendMessage('別の案を考える'),
            style: OutlinedButton.styleFrom(
              backgroundColor: Colors.white,
              foregroundColor: kPrimary,
              side: const BorderSide(color: kPrimary),
              padding: const EdgeInsets.symmetric(vertical: 10),
              shape: const StadiumBorder(),
            ),
            child: const Text('他のstep案を考える >',
                maxLines: 1,
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: ElevatedButton(
            onPressed: _isLoading ? null : () => _sendMessage(_startOption),
            style: ElevatedButton.styleFrom(
              backgroundColor: kPrimary,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(vertical: 10),
              shape: const StadiumBorder(),
            ),
            child: const Text('この案で決定 >',
                maxLines: 1,
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
          ),
        ),
      ],
    );
  }

  // 前の案は、線でくぎった、文字だけの一覧にする
  Widget _oldPlanList(List planSteps) {
    return Column(
      children: [
        for (var i = 0; i < planSteps.length; i++)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 7),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Colors.black87)),
            ),
            child: Row(
              children: [
                Text('${i + 1}',
                    style: const TextStyle(fontSize: 16, color: kText)),
                const Text('step',
                    style: TextStyle(fontSize: 10, color: kText)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    ((planSteps[i] as Map)['title'] ?? '').toString(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, color: kText),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _bubble(
    Map<String, dynamic> msg, {
    required bool isLast,
    required bool isLatestPlan,
  }) {
    final isUser = msg['sender'] == 'user';
    final options = msg['options'] ?? [];
    final planSteps = msg['steps'];
    final hasPlan = !isUser && planSteps is List && planSteps.isNotEmpty;
    final textStyle = TextStyle(
      fontSize: 15,
      color: isUser ? Colors.white : kText,
      height: 1.75,
    );

    final List<Widget> children = [];
    if (hasPlan) {
      final intro = (msg['intro'] ?? '').toString();
      if (intro.isNotEmpty) {
        children.add(Text(intro, style: textStyle));
        children.add(const SizedBox(height: 10));
      }
      if (isLatestPlan) {
        for (var i = 0; i < planSteps.length; i++) {
          final st = Map<String, dynamic>.from(planSteps[i] as Map);
          children.add(StepPill(
            n: i + 1,
            title: (st['title'] ?? '').toString(),
            dateText: stepDateText(st),
            hint: (st['hint'] ?? '').toString(),
          ));
        }
      } else {
        children.add(_oldPlanList(planSteps));
      }
    } else {
      children.add(Text((msg['text'] ?? '').toString(), style: textStyle));
    }

    // ボタンは、いちばん新しい吹き出しだけに出す
    if (!isUser && isLast && options is List && options.isNotEmpty) {
      children.add(const SizedBox(height: 12));
      final hasPair = hasPlan &&
          options.contains('この案で決定') &&
          options.contains('別の案を考える');
      if (hasPair) {
        children.add(_planButtons());
      } else {
        for (final opt in options) {
          children.add(_optionButton(opt.toString()));
        }
      }
    }

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 10),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        constraints: const BoxConstraints(maxWidth: 340),
        decoration: BoxDecoration(
          color: isUser ? kPrimary : kPinkLight,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }

  // 「＋」を押したときに出る、できることの一覧
  void _openActions() {
    final List<List<String>> actions = [];
    if (_consultMode) {
      for (final c in _consultChips) {
        actions.add([c, c]);
      }
    } else if (_goal.steps.isNotEmpty) {
      actions.add(['この案で決定', _startOption]);
      for (final c in _planChips) {
        actions.add([c, c]);
      }
    } else {
      actions.add(['計画を作ってもらう', '計画を確定してスケジュールを作成する']);
    }
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('できること',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: kText)),
              const SizedBox(height: 8),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: actions
                      .map(
                        (a) => ListTile(
                          dense: true,
                          title: Text(a[0],
                              style: const TextStyle(
                                  fontSize: 14, fontWeight: FontWeight.bold)),
                          trailing: const Icon(Icons.chevron_right,
                              color: kPrimary),
                          onTap: () {
                            Navigator.pop(sheetContext);
                            if (!_isLoading) _sendMessage(a[1]);
                          },
                        ),
                      )
                      .toList(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // 下の部分（デザイン案: うすいピンクの台に、白い入力欄と、画面を切り替えるメニュー）
  Widget _inputPanel() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.only(top: 12),
      decoration: const BoxDecoration(
        color: Color(0xFFFFE6E6),
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(30),
          topRight: Radius.circular(30),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Container(
              padding: const EdgeInsets.fromLTRB(8, 5, 6, 5),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(28),
              ),
              child: Row(
                children: [
                  InkWell(
                    onTap: _openActions,
                    customBorder: const CircleBorder(),
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: kPrimary, width: 1.5),
                      ),
                      child: const Icon(Icons.add, color: kPrimary, size: 20),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _inputController,
                      onSubmitted: _isLoading ? null : _sendMessage,
                      decoration: InputDecoration(
                        hintText: _consultMode ? '相談したいことを書く' : 'チャット',
                        hintStyle: const TextStyle(
                            color: Colors.black87, fontSize: 14),
                        isDense: true,
                        border: InputBorder.none,
                        contentPadding:
                            const EdgeInsets.symmetric(vertical: 10),
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: _isLoading
                        ? null
                        : () => _sendMessage(_inputController.text),
                    customBorder: const CircleBorder(),
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: const BoxDecoration(
                          color: kPrimary, shape: BoxShape.circle),
                      child: const Icon(Icons.arrow_upward,
                          color: Colors.white, size: 20),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          // 他の画面に行けるメニュー（キーボードが出ている間は、自動で隠れる）
          const AppBottomBar(current: 1),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final messages = _messages;
    // いちばん新しい「案」の吹き出しの位置（ここだけ、ボタンつきで見せる）
    var latestPlanIndex = -1;
    for (var i = 0; i < messages.length; i++) {
      final st = messages[i]['steps'];
      if (st is List && st.isNotEmpty) latestPlanIndex = i;
    }

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(toolbarHeight: 44),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            children: [
              _modeToggle(),
              if (kDemoMode)
                const Padding(
                  padding: EdgeInsets.only(bottom: 4),
                  child: Text('デモ版: AIの代わりに、決まった返事を返しています',
                      style: TextStyle(fontSize: 11, color: Colors.black45)),
                ),
              if (_consultMode && widget.focusStep != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(28, 0, 28, 8),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: kPinkLight,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '相談中のstep: ${widget.focusStep}',
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: kPrimary),
                    ),
                  ),
                ),
              Expanded(
                child: ListView.builder(
                  controller: _scrollController,
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
                  itemCount: messages.length,
                  itemBuilder: (context, index) => _bubble(
                    messages[index],
                    isLast: index == messages.length - 1,
                    isLatestPlan: index == latestPlanIndex,
                  ),
                ),
              ),
              if (_isLoading)
                Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: Column(
                    children: [
                      const CircularProgressIndicator(color: kPrimary),
                      const SizedBox(height: 6),
                      Text('${aiName}が考え中…（少し時間がかかります）',
                          style:
                              TextStyle(fontSize: 12, color: Colors.black54)),
                    ],
                  ),
                ),
              _quickReplies(),
              _inputPanel(),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================
// ❹ stepの進行メモ
// ============================================================
class StepRecordScreen extends StatefulWidget {
  final Goal goal;
  final Map<String, dynamic> step;
  const StepRecordScreen({super.key, required this.goal, required this.step});

  @override
  State<StepRecordScreen> createState() => _StepRecordScreenState();
}

class _StepRecordScreenState extends State<StepRecordScreen> {
  late String _result; // 'できた' か 'できなかった'
  final TextEditingController _memoController = TextEditingController();
  bool _saved = false;
  bool _loadingFeedback = false;
  String _feedback = '';
  // false の間は、感想を隠して、クラッカーだけを見せる
  bool _revealed = true;
  int _xpGain = 0;
  int _newLevel = 0;
  bool _levelUp = false;
  List<String> _newBadges = [];
  List<int> _newBadgeTiers = [];

  @override
  void initState() {
    super.initState();
    _result = widget.step['status'] == 'できなかった' ? 'できなかった' : 'できた';
    _memoController.text = (widget.step['memo'] ?? '').toString();
  }

  // AIが間に合わないとき・失敗したときの、代わりの言葉
  String _localFeedback() {
    final goal = widget.goal;
    if (goal.isCompleted) {
      return '目標達成、おめでとうございます！最後までやりきったこと、本当にすごいです。';
    }
    if (_result == 'できた') {
      return 'できたね、ナイス！一歩ずつ、ちゃんと進んでいます。あと${goal.steps.length - goal.doneCount}個です。';
    }
    return 'お疲れさま。できない日があっても大丈夫。次は、もっと小さな一歩から始めてみよう。';
  }

  Future<void> _fetchFeedback() async {
    final goal = widget.goal;
    final step = widget.step;
    try {
      final response = await postApi(
        Uri.parse('$apiBase/api/feedback'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'goal': goal.title,
          'stepTitle': step['title'],
          'result': _result,
          'memo': step['memo'] ?? '',
          'doneCount': goal.doneCount,
          'total': goal.steps.length,
          'completed': goal.isCompleted,
          'persona': PersonaRepo.toServerJson(),
        }),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        final msg = (data['message'] ?? '').toString().trim();
        if (msg.isNotEmpty) _feedback = msg;
      }
    } catch (_) {
      // 失敗したら、代わりの言葉を使う
    }
    if (_feedback.isEmpty) _feedback = _localFeedback();
    step['feedback'] = _feedback;
    await GoalRepo.save();
    if (mounted) {
      setState(() {
        _loadingFeedback = false;
      });
    }
  }

  Future<void> _save() async {
    final step = widget.step;
    final goal = widget.goal;
    final wasCompleted = goal.isCompleted;
    final before = computeStats();
    final prevStatus = (step['status'] ?? '未達成').toString();
    final newStatus = _result == 'できた' ? '達成' : 'できなかった';

    // 前のstepが終わっていなければ、まとめて達成にするか聞く
    final List<Map<String, dynamic>> skipped = [];
    if (newStatus == '達成') {
      final idx = goal.steps.indexOf(step);
      for (var i = 0; i < idx; i++) {
        if (goal.steps[i]['status'] != '達成') skipped.add(goal.steps[i]);
      }
    }
    if (skipped.isNotEmpty) {
      final bulk = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('前のstepも、まとめて達成にする？'),
          content: Text('まだ終わっていないstepが ${skipped.length} 個あります。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('このstepだけ'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('まとめて達成'),
            ),
          ],
        ),
      );
      if (bulk == null) return; // 閉じたら、記録しない
      if (bulk) {
        final now = DateTime.now().toIso8601String();
        for (final st in skipped) {
          st['status'] = '達成';
          st['auto'] = true;
          st['recordedAt'] = now;
        }
      }
    }
    if (!mounted) return;
    // できなかったstepを、あとで達成したら「立ち直り」
    if (prevStatus == 'できなかった' && newStatus == '達成') {
      step['retried'] = true;
    }
    step['status'] = newStatus;
    step.remove('auto'); // 自分で記録したので、「まとめて達成」ではなくなる
    step['memo'] = _memoController.text.trim();
    step['recordedAt'] = DateTime.now().toIso8601String();
    final after = computeStats();
    _xpGain = after.xp - before.xp;
    _levelUp = after.level > before.level;
    _newLevel = after.level;
    _newBadges = [];
    _newBadgeTiers = [];
    for (final f in kBadgeFamilies) {
      final tb = f.tierOf(before);
      final ta = f.tierOf(after);
      if (ta > tb) {
        _newBadges.add('${f.name} ${kTierNames[ta]}');
        _newBadgeTiers.add(ta);
      }
    }
    await GoalRepo.save();
    if (!mounted) return;
    setState(() {
      _saved = true;
      _loadingFeedback = true;
      // 「できた」のときは、先にクラッカーを見せてから、感想を表示する
      _revealed = _result != 'できた';
    });
    if (!_revealed) {
      Future.delayed(Duration(milliseconds: _revealDelayMs), () {
        if (mounted) setState(() => _revealed = true);
      });
    }
    // 目標を、全部達成したら、お祝い
    if (!wasCompleted && widget.goal.isCompleted) {
      final g = widget.goal;
      showCelebration(
        title: '目標達成！',
        message: '「${g.title}」をやりきりました。ここまで続けたこと、本当にすごい！',
        chips: [
          '${g.steps.length} step 達成',
          if (g.daysTaken != null) '${g.daysTaken} 日で達成',
          '+50 XP',
        ],
      );
    }
    await _fetchFeedback();
  }

  Widget _resultTile(String label, IconData icon) {
    final selected = _result == label;
    final isGood = label == 'できた';
    // できた = 水色。できなかった = 選んだときはオレンジ。選んでいないときは、灰色
    final Color accent = isGood ? kDone : kPrimary;
    const grey = Color(0xFFBDBDBD);
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _result = label),
        borderRadius: BorderRadius.circular(42),
        child: Container(
          height: 152,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(42),
            border: Border.all(
              color: selected ? accent : grey,
              width: selected ? 3 : 1.5,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(label,
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: selected ? kText : Colors.black45)),
              const SizedBox(height: 14),
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected ? accent : Colors.white,
                  border: Border.all(color: selected ? accent : grey, width: 3),
                ),
                child: Icon(icon,
                    size: 38, color: selected ? Colors.white : grey),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _formView() {
    final goal = widget.goal;
    final index = goal.steps.indexOf(widget.step);
    final no = index < 0 ? 1 : index + 1;
    final total = goal.steps.isEmpty ? 1 : goal.steps.length;
    final title = widget.step['title'].toString();
    final hint = (widget.step['hint'] ?? '').toString();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text('$no',
                style: const TextStyle(
                    fontSize: 44, fontWeight: FontWeight.w900, color: kPrimary)),
            Text('/$total',
                style: const TextStyle(
                    fontSize: 26, fontWeight: FontWeight.w900, color: kPrimary)),
            const Padding(
              padding: EdgeInsets.only(left: 4, bottom: 6),
              child: Text('step',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: Colors.black54)),
            ),
          ],
        ),
        StepProgressBar(value: no / total),
        const SizedBox(height: 24),
        Text('Step$no｜$title',
            style: const TextStyle(
                fontSize: 17, fontWeight: FontWeight.normal, color: kText)),
        if (hint.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('終わった目印: $hint',
              style: const TextStyle(fontSize: 13, color: Colors.black54)),
        ],
        const SizedBox(height: 20),
        Row(
          children: [
            _resultTile('できた', Icons.check),
            const SizedBox(width: 12),
            _resultTile('できなかった', Icons.close),
          ],
        ),
        const SizedBox(height: 24),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: kPrimary, width: 1.5),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('一言メモ',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
              TextField(
                controller: _memoController,
                maxLines: 5,
                minLines: 3,
                decoration: const InputDecoration(
                  hintText: '気づいたこと、不安だったことなど',
                  border: InputBorder.none,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        PillButton(label: '記録する', onPressed: _save),
      ],
    );
  }

  // クラッカーを見せてから、感想を出すまでの時間（ミリ秒）
  int get _revealDelayMs {
    var ms = 1900;
    if (_levelUp) ms += 1300;
    ms += _newBadges.length * 1300;
    return ms > 6500 ? 6500 : ms;
  }

  List<int> _rewardTiers() {
    final t = <int>[];
    if (_levelUp) t.add(0);
    t.addAll(_newBadgeTiers);
    return t;
  }

  List<String> _rewardLines() {
    final lines = <String>[];
    if (_levelUp) {
      lines.add('Lv${_newLevel + 1} にレベルアップ！　${kLevelNames[_newLevel]}');
    }
    for (final b in _newBadges) {
      lines.add('バッジ獲得: $b');
    }
    return lines;
  }

  Widget _rewardChips() {
    final List<Widget> chips = [];

    Widget pill(String t, {bool strong = false}) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: strong ? kPrimary : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: kPrimary),
        ),
        child: Text(t,
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: strong ? Colors.white : kPrimary)),
      );
    }

    if (_xpGain > 0) chips.add(pill('+$_xpGain XP'));
    if (_levelUp) {
      chips.add(pill('Lv${_newLevel + 1} にレベルアップ！　${kLevelNames[_newLevel]}',
          strong: true));
    }
    for (final b in _newBadges) {
      chips.add(pill('バッジ獲得: $b', strong: true));
    }
    if (chips.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.center,
      children: chips,
    );
  }

  Widget _feedbackView() {
    final goal = widget.goal;
    final text = _feedback.isEmpty ? _localFeedback() : _feedback;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 24),
        Center(
          child: Container(
            width: 64,
            height: 64,
            alignment: Alignment.center,
            decoration:
                const BoxDecoration(color: kPrimary, shape: BoxShape.circle),
            child: Text(aiName,
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.bold)),
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: kPinkLight,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(text,
              style:
                  const TextStyle(fontSize: 16, height: 1.7, color: kText)),
        ),
        const SizedBox(height: 10),
        if (_loadingFeedback)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2, color: kPrimary),
              ),
              SizedBox(width: 8),
              Text('${aiName}が感想を書いています…',
                  style: TextStyle(fontSize: 12, color: Colors.black54)),
            ],
          ),
        const SizedBox(height: 24),
        if (goal.isCompleted) ...[
          PillButton(label: '次の目標を作る', onPressed: startNewGoal),
          const SizedBox(height: 8),
        ],
        PillButton(
            label: '進行状況を見る', onPressed: () => showGoalRecords(goal)),
        TextButton.icon(
          onPressed: () =>
              openConsult(goal, focusStep: widget.step['title'].toString()),
          icon: const Icon(Icons.chat_bubble_outline, color: kPrimary),
          label: const Text('このstepについて相談する',
              style: TextStyle(color: kPrimary, fontWeight: FontWeight.bold)),
        ),
        TextButton(
          onPressed: () => goHomeTab(0),
          child: const Text('ホームへ戻る',
              style: TextStyle(color: kPrimary, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leadingWidth: 56,
        leading: Padding(
          padding: const EdgeInsets.only(left: 20),
          child: Center(
            child: InkWell(
              onTap: () => Navigator.pop(context),
              customBorder: const CircleBorder(),
              child: Container(
                width: 26,
                height: 26,
                decoration: const BoxDecoration(
                    color: kPrimary, shape: BoxShape.circle),
                child: const Icon(Icons.arrow_back,
                    color: Colors.white, size: 16),
              ),
            ),
          ),
        ),
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                  child: _saved
                      ? AnimatedOpacity(
                          opacity: _revealed ? 1.0 : 0.0,
                          duration: const Duration(milliseconds: 600),
                          child: IgnorePointer(
                            ignoring: !_revealed,
                            child: _feedbackView(),
                          ),
                        )
                      : _formView(),
                ),
              ),
            ),
          ),
          if (_saved && _result == 'できた') ...[
            const Positioned.fill(
              child: ConfettiLayer(
                  count: 90, burst: true, duration: Duration(milliseconds: 3200)),
            ),
            const Positioned.fill(
              child: ConfettiLayer(
                  count: 30, duration: Duration(milliseconds: 3200)),
            ),
            Positioned.fill(
              child: StepRewardPop(
                xp: _xpGain,
                lines: _rewardLines(),
                lineTiers: _rewardTiers(),
                durationMs: _revealDelayMs + 400,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
