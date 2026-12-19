const express = require('express');
const cors = require('cors');
const http = require('http');
const path = require('path');
const fs = require('fs');
const os = require('os');

const app = express();
app.use(cors());
app.use(express.json());

// アプリの画面（flutter build web で作ったもの）を、このサーバーから配信する。
// index.js と同じ場所の「web」フォルダに入れると、スマホのブラウザから開ける
const WEB_DIR = process.env.STEPLOG_WEB || path.join(__dirname, 'web');
if (fs.existsSync(WEB_DIR)) {
  app.use(express.static(WEB_DIR));
}

const CONFIRM = '計画を確定してスケジュールを作成する';
const MODEL = 'qwen2.5:3b'; // ふだんの会話用のAI
const MODEL_PLAN = MODEL; // 計画づくりだけ別のAI（例: 'qwen2.5:7b'）にしたいときは、ここを書き換える

// ------------------------------------------------------------
// Ollama（AI）を呼び出す
// ------------------------------------------------------------
function callOllama(prompt, temperature = 0.4, numPredict = 600, model = MODEL) {
  return new Promise((resolve, reject) => {
    const postData = JSON.stringify({
      model: model,
      prompt: prompt,
      stream: false,
      format: 'json',
      keep_alive: '30m',
      options: {
        temperature: temperature,
        num_predict: numPredict
      }
    });

    const options = {
      hostname: '127.0.0.1',
      port: 11434,
      path: '/api/generate',
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        'Content-Length': Buffer.byteLength(postData)
      }
    };

    const req = http.request(options, (res) => {
      let data = '';
      res.on('data', (chunk) => (data += chunk));
      res.on('end', () => {
        try {
          const parsed = JSON.parse(data);
          resolve(JSON.parse(parsed.response));
        } catch (e) {
          resolve({});
        }
      });
    });

    req.on('error', (e) => reject(e));
    req.write(postData);
    req.end();
  });
}

// ------------------------------------------------------------
// 日付まわり（yyyy-MM-dd の文字列で扱う）
// ------------------------------------------------------------
function parseDate(str) {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(str || ''));
  if (!m) return null;
  return new Date(Date.UTC(+m[1], +m[2] - 1, +m[3]));
}

function fmtDate(d) {
  return d.toISOString().slice(0, 10);
}

function addDays(d, n) {
  return new Date(d.getTime() + n * 86400000);
}

function shortDate(str) {
  const d = parseDate(str);
  return d ? `${d.getUTCMonth() + 1}/${d.getUTCDate()}` : '';
}

function rangeText(step) {
  if (!step.start) return '';
  const a = shortDate(step.start);
  const b = shortDate(step.end);
  return a === b ? `（${a}）` : `（${a}〜${b}）`;
}

// 今日〜期限の間を、ステップ数で均等に分けて日付をつける
function assignDates(steps, today, deadline) {
  const t = parseDate(today);
  const d = parseDate(deadline);
  if (!t || !d || d < t || steps.length === 0) return steps;

  const totalDays = Math.round((d - t) / 86400000) + 1;
  const n = steps.length;

  return steps.map((s, i) => {
    const startOff = Math.floor((i * totalDays) / n);
    let endOff = Math.floor(((i + 1) * totalDays) / n) - 1;
    if (endOff < startOff) endOff = startOff;
    return { ...s, start: fmtDate(addDays(t, startOff)), end: fmtDate(addDays(t, endOff)) };
  });
}

// ------------------------------------------------------------
// 便利関数
// ------------------------------------------------------------
// 全角・半角の違いをそろえる（例: ２０→20、ﾐﾁ→ミチ）
function nfkc(x) {
  return String(x || '').normalize('NFKC');
}

// 文頭の「〇〇は」「〇〇さんは」のような、名前や主語を取り除く
function stripName(title, nickname) {
  const original = String(title || '');
  let t = nfkc(original);
  let changed = false;
  const name = nfkc(nickname).trim();
  if (name) {
    const esc = name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    const re = new RegExp('^' + esc + '(?:(?:さん|くん|ちゃん|君)(?:は|が|の|も)?|(?:は|が|の|も))[、,\\s]*');
    if (re.test(t)) {
      t = t.replace(re, '');
      changed = true;
    }
  }
  const generic = /^(ユーザー|あなた|私|わたし|自分)(は|が)[、,\s]*/;
  if (generic.test(t)) {
    t = t.replace(generic, '');
    changed = true;
  }
  return changed ? t.trim() || original : original;
}

function normalizeSteps(raw, nickname = '') {
  if (!Array.isArray(raw)) return [];
  return raw
    .map((s) => {
      if (typeof s === 'string') return { title: s, hint: '' };
      if (s && typeof s === 'object') {
        return {
          title: String(s.do || s.title || s.action || ''),
          hint: String(s.output || s.done || s.hint || '')
        };
      }
      return { title: '', hint: '' };
    })
    .map((o) => ({
      title: stripName(o.title.replace(/^\s*\d+[\.．、]\s*/, '').trim(), nickname),
      hint: o.hint.trim().slice(0, 40)
    }))
    .filter((o) => o.title.length > 0 && !/^タスク\s*\d*$/.test(o.title))
    .slice(0, 12)
    .map((o, i) => ({ id: i + 1, title: o.title, hint: o.hint, status: '未達成' }));
}

// 「調べる」「学ぶ」のような、短すぎて何をするか分からないstepが、2つ以上あるか
function planIsVague(steps) {
  return steps.filter((st) => st.title.length < 5).length >= 2;
}

function planResponse(steps, header, reply) {
  const list = steps.map((s) => `${s.id}. ${s.title}${rangeText(s)}`).join('\n');
  const replyBlock = reply ? `\n\n${reply}` : '';
  const intro = `${header}${replyBlock}`;
  const outro = 'この案でよければ「この案で決定」を押してください。変えたいときは、下のボタンか、文章で伝えてください。';
  return {
    result: `${intro}\n\n【スケジュール一覧】\n${list}\n\n${outro}`,
    intro: intro,
    outro: outro,
    options: ['この案で決定', '別の案を考える'],
    isFinal: true,
    steps: steps
  };
}

// AIが出した選択肢から、意味のないものを取り除く（0個になってもよい）
function cleanChoices(raw) {
  if (!Array.isArray(raw)) return [];
  return raw
    .map(String)
    .map((o) => o.trim())
    .filter((o) => o && o.length >= 2 && o.length <= 30 && !o.includes('確定'))
    .filter((o) => !/^(選択肢|選択|オプション)\s*\d*$/.test(o))
    .filter((o) => !/^(了解|りょうかい|わかりました|分かりました|OK|もっと詳しく|もう少し詳しく|詳しく|教えて$)/i.test(o))
    .slice(0, 3);
}

// 選択肢は、必要なときだけ出す。「計画を作る」は、ある程度答えてもらってから
function buildOptions(raw, isFirst, userSaid) {
  const choices = cleanChoices(raw);
  const ready = !isFirst && userSaid.length >= 3;
  return ready ? [...choices.slice(0, 2), CONFIRM] : choices;
}

function extractUserSaid(hist) {
  const items = hist
    .filter((m) => m.sender === 'user')
    .map((m) => String(m.text || '').replace(/^目標:\s*/, '').trim().slice(0, 100))
    .filter((t) => t && !t.includes('確定') && !t.includes('スタート') && !t.includes('調整する') && !/^選択肢\s*\d*$/.test(t));
  const unique = items.filter((t, i) => i === 0 || t !== items[i - 1]);
  return unique.slice(-12);
}

function bulletList(items) {
  return items.length ? items.map((t) => `- ${t}`).join('\n') : '- （まだなし）';
}

function infoBlock(info) {
  const dl = info.deadline ? `${info.deadline}（今日は${info.today}）` : 'なし（今日は' + info.today + '）';
  return `【期限】: ${dl}\n【ユーザーのメモ】: ${info.note || 'なし'}${info.persona ? '\n' + info.persona : ''}`;
}

// ------------------------------------------------------------
// A. 計画を新しく作る
// ------------------------------------------------------------
async function createPlan(goal, userSaid, info, opts = {}) {
  const previous = Array.isArray(opts.previous) ? opts.previous.map(String).slice(0, 12) : [];
  const prevBlock = previous.length
    ? `【前の案（これとは違う進め方にする）】:\n${previous.map((t, i) => `${i + 1}. ${t}`).join('\n')}\n`
    : '';

  const prompt = `
あなたは目標達成の計画を作るAIです。

【ユーザーの目標】: "${goal}"
${infoBlock(info)}
【ユーザーがこれまでに伝えたこと（古い順）】:
${bulletList(userSaid)}
${prevBlock}
【指示】
- 「期限」「メモ」「ユーザーが伝えたこと」を材料にして、実行順のタスクを5つ作る。
- 各タスクは、「do」（自分がやる行動）と「output」（その行動が終わったとき、手元に残るもの・できたと分かる目印）の2つで書く。
- do は、8〜14文字ほどの短い行動の文にする（スマホの画面で、1行に収まる長さ）。何を・どれだけするかが分かるようにする。「調べる」「学ぶ」「始める」のような1語だけの書き方は禁止。主語や名前（ユーザーの呼び名など）は書かない。細かい内容は output に書く。（書き方の型: 「〜を3つ書き出す」「〜を1枚描く」）
- 目標があいまいなとき（種類・対象・数・形が決まっていないとき）は、1〜2つ目のタスクで、それを具体的に決める作業を入れる。
- 1つ目のタスクは、今日5分でできる小さな行動にする。
- 5つのタスクで、目標の達成（完成・実行）そのものまで到達するようにする。準備だけで終わらせない。
- 期限があるなら、期限までに終わる量にする。
- 情報が足りないところは、ふつうの人が無理なく続けられる前提で補い、その前提を assumption に短く書く（40文字以内。ユーザーの名前は入れない）。
- 目標に必要な一般的な手順は、AI自身の知識で補ってよい。ただし、ユーザーが言っていない特定のツール名・商品名・サービス名は入れない。
- 金額・期間・人数などの数字は、ユーザーが言った数字をそのまま使う。
- 前の発言と食い違うときは、新しい発言（リストの下のほう）を優先する。
- 専門知識や特別な道具が必要なことは入れない。
${previous.length ? '- 「前の案」と同じタスクを並べない。同じ目標に向かう、違う進め方にする。\n' : ''}
【出力】キーが steps と assumption のJSONオブジェクト。steps は5つの配列で、各要素は、キーが do と output のオブジェクト。assumption は前提を書いた文字列。`;

  const temp = previous.length ? 0.6 : 0.3;
  let ai = await callOllama(prompt, temp, 900, MODEL_PLAN);
  let steps = normalizeSteps(ai.steps, info.nickname);

  // 短すぎる（あいまいな）案だったら、1回だけ作り直させる
  if (steps.length > 0 && planIsVague(steps)) {
    const bad = steps.map((st) => st.title).slice(0, 5).join(' / ');
    ai = await callOllama(
      prompt +
        `\n\n【重要】前の出力は、短すぎて何をするか分かりませんでした（ダメな例: ${bad}）。各タスクの do は、何を・どれだけするかが分かる、8〜14文字ほどの短い文にしてください（名前や主語は書かない）。`,
      0.5,
      900,
      MODEL_PLAN
    );
    const retry = normalizeSteps(ai.steps, info.nickname);
    if (retry.length > 0) steps = retry;
  }
  steps = assignDates(steps, info.today, info.deadline);

  if (steps.length === 0) {
    return {
      result: 'スケジュールをうまく作れませんでした。もう一度お試しください。',
      options: [CONFIRM],
      isFinal: false,
      steps: []
    };
  }

  const assumption = typeof ai.assumption === 'string' ? ai.assumption.trim().slice(0, 60) : '';
  const lead = previous.length ? '別の案を作りました！' : opts.first ? 'まずは1案を作りました！' : 'スケジュールを作成しました！';
  return planResponse(steps, assumption ? `${lead}\n前提: ${assumption}` : lead);
}

// ------------------------------------------------------------
// B. できあがった計画を修正する（細分化など）
// ------------------------------------------------------------
async function editPlan(goal, currentSteps, request, userSaid, info) {
  const list = currentSteps.map((t, i) => `${i + 1}. ${t}`).join('\n');
  const prompt = `
あなたは、ユーザーの目標達成を手伝うAIです。ユーザーの依頼に答え、必要ならスケジュールを修正します。

【ユーザーの目標】: "${goal}"
${infoBlock(info)}
【ユーザーがこれまでに伝えたこと】:
${bulletList(userSaid)}
【現在のスケジュール】:
${list}

【ユーザーの依頼】: "${request}"

【やること】
- 依頼が質問・説明の要求（「教えて」「どうやって」「どうすれば」など）なら、AI自身の知識で、具体的で正確な内容を "reply" に書く。（250文字以内。手順なら番号つきで）
- 依頼がスケジュールへの追加・変更なら、"steps" を修正する。
- 「教えて」と「スケジュールに入れて」の両方を求めているなら、教える内容を "reply" に書き、その手順を1つずつ "steps" に組み込む。（手順が5つなら、5つのタスクとして加える）
- 手順やタスクを追加するときは、ふさわしい位置に、実行順に差し込む。（例: 準備のタスクのあとに、実行の手順を入れる）
- 依頼と関係のないタスクは、そのまま残す。
- 「stepをN個にする」と言われたら、ちょうどN個のスケジュールにまとめ直す。
- 「別の案」「作り直して」と言われたら、同じ目標に向かう、違う進め方で全体を考え直す。
- 「もっと簡単に」と言われたら、各タスクを小さく、取りかかりやすくする。「もう少し挑戦的に」と言われたら、各タスクを少しだけ手ごたえのあるものにする。
- 「もっと具体的に」と言われたら、各タスクを、何を・どれだけするかが分かる、8〜14文字ほどの短い文に書き直す。数や時間を入れる。
- ユーザーが言っていない特定のツール名・商品名・サービス名は、追加しない。
- "steps" は必ず全体を出力する。変更がないときも、現在のスケジュールをそのまま書く。最大12個。
- 各タスクは、名前や主語を書かず、8〜14文字ほどの短い行動の文（「〜する」で終わる）にする。

【出力】キーが reply と steps のJSONオブジェクト。reply はユーザーへの答えの文字列（なければ空文字）。steps はスケジュール全体を、実行順に並べた文字列の配列。`;

  const ai = await callOllama(prompt, 0.2, 1100);
  const reply = typeof ai.reply === 'string' ? ai.reply.trim() : '';
  const steps = assignDates(normalizeSteps(ai.steps, info.nickname), info.today, info.deadline);

  // スケジュールが作れなかった場合
  if (steps.length === 0) {
    return {
      result: reply || 'うまく変更できませんでした。もう少し具体的に書いてもらえますか？\n例：「3番目を2つに分けたい」',
      options: [],
      isFinal: false,
      steps: []
    };
  }

  // スケジュールに変更がなかった場合は、答えだけを返す
  const same =
    steps.length === currentSteps.length &&
    steps.every((st, i) => st.title === String(currentSteps[i]).trim());
  if (same) {
    return {
      result: reply || '変更はありませんでした。どう変えたいか、もう少し具体的に書いてください。',
      options: [],
      isFinal: false,
      steps: []
    };
  }

  return planResponse(steps, '変更しました！', reply);
}

// ------------------------------------------------------------
// C. 通常の相談
// ------------------------------------------------------------
function pickResult(ai, userInput) {
  return typeof ai.result === 'string' && ai.result.trim()
    ? ai.result.trim()
    : `「${userInput}」について整理します。もう少し詳しく教えてください。`;
}

async function chat(goal, userSaid, lastAIText, userInput, isFirst, info) {
  const modeRule = isFirst
    ? `7. これは最初の返事です。計画は出さず、状況を知るための質問を1つだけする。ただし、期限やメモにすでに書いてあることは聞かない。
8. 質問の答えの候補があるときだけ、optionsに、答えとしてそのまま言える短い文（20文字以内）を2〜3個入れる。質問文にはしない。
   例（別の目標の場合）: 質問「1日にどれくらい時間を使えますか？」→ options ["30分くらい", "1時間くらい"]`
    : `7. ユーザーの最新の発言に、直接答える。「教えて」と聞かれたら、AI自身の知識で、具体的な手順や情報を答える。
8. あなたが質問をして、答えの候補がはっきりあるときだけ、optionsに、答えとしてそのまま言える短い文（20文字以内）を2〜3個入れる。質問をしないときは、options は空の配列にする。「了解しました」「もっと詳しく」のような、意味のない選択肢は入れない。`;

  const prompt = `
あなたは、目標達成を手伝う、やさしいAIコーチです。短く、身近な言葉で答えてください。

【ユーザーの目標】: "${goal}"
${infoBlock(info)}
【ユーザーがこれまでに伝えたこと（古い順）】:
${bulletList(userSaid)}
【直前のAIの返事】: "${lastAIText}"
【ユーザーの最新の発言】: "${userInput}"

【ルール】
1. 感想や前置きは書かず、すぐ本題に入る。目標の言い換え（「あなたは〜と設定しています」など）もしない。【ユーザーについて】に呼び名が書かれていないときは、名前で呼びかけない。
2. resultは日本語で120文字以内。ただし、手順を教えるときは、番号つきで最大6項目、250文字以内にする。
3. ユーザーの状況（立場、予算、期間など）に合った、身近で簡単な方法だけを提案する。
4. 専門知識・特別な道具・高い費用が必要な方法は提案しない。
5. ユーザーが話題にしていない新しい手段を、勝手に持ち出さない。
6. 金額・期間などの数字は、ユーザーが言った数字をそのまま使う。勝手に変えない。直前のAIの返事と同じ内容は、繰り返さない。
${modeRule}

【出力】キーが result と options のJSONオブジェクト。result はユーザーへの回答の文字列。options は、ユーザーが押すボタンの文字を並べた文字列の配列（ボタンが不要なときは空の配列）。`;

  let ai = await callOllama(prompt, 0.3);
  let result = pickResult(ai, userInput);

  // 直前の返事とほぼ同じなら、温度を上げて、もう一度だけ作り直す
  if (lastAIText && result.slice(0, 25) === lastAIText.slice(0, 25)) {
    ai = await callOllama(
      prompt + '\n\n【重要】直前の返事と同じ内容は禁止です。違う視点で、ユーザーの最新の発言に答えてください。',
      0.8
    );
    result = pickResult(ai, userInput);
  }

  return {
    result: result,
    options: buildOptions(ai.options, isFirst, userSaid),
    isFinal: false,
    steps: []
  };
}

// ------------------------------------------------------------
// ペルソナ（ユーザーのプロフィール）を、AIへの文章にする
// ------------------------------------------------------------
function personaBlock(p) {
  if (!p || typeof p !== 'object') return '';
  const lines = [];
  const name = nfkc(p.nickname).trim().slice(0, 20);
  if (name) lines.push(`呼び名: ${name}`);
  const ageDigits = nfkc(p.age).replace(/[^0-9]/g, '').slice(0, 3);
  if (ageDigits) lines.push(`年齢: ${ageDigits}歳`);
  if (p.status) lines.push(`立場: ${String(p.status).slice(0, 20)}`);
  if (Array.isArray(p.traits) && p.traits.length) {
    lines.push(`性格・傾向: ${p.traits.slice(0, 6).map((t) => String(t).slice(0, 20)).join('、')}`);
  }
  if (p.traitNote) lines.push(`性格の補足: ${String(p.traitNote).slice(0, 200)}`);
  if (p.tone) lines.push(`希望の話し方: ${String(p.tone).slice(0, 20)}`);
  if (p.toneNote) lines.push(`話し方の補足: ${String(p.toneNote).slice(0, 200)}`);
  if (p.about) lines.push(`本人のメモ: ${String(p.about).slice(0, 300)}`);
  if (lines.length === 0) return '';
  return `【ユーザーについて】\n${lines.map((l) => `- ${l}`).join('\n')}\n※この情報は、話し方や、提案のむずかしさを合わせるために使う。毎回は持ち出さない。`;
}

// ------------------------------------------------------------
// D. 相談モード（計画は変えずに、悩みや困りごとに答える）
// ------------------------------------------------------------
async function consult(goal, userInput, hist, stepsDetail, focusStep, info) {
  const aiName = info.aiName || 'ミチ';
  const lines = (Array.isArray(stepsDetail) ? stepsDetail : []).slice(0, 12).map((s, i) => {
    const memo = s && s.memo ? ` メモ: ${String(s.memo).slice(0, 80)}` : '';
    return `${i + 1}. ${String((s && s.title) || '')}（${String((s && s.status) || '未達成')}）${memo}`;
  });
  const talk = hist
    .slice(-8)
    .map((m) => `${m.sender === 'user' ? 'ユーザー' : aiName}: ${String(m.text || '').slice(0, 200)}`)
    .join('\n');
  const lastAI = [...hist].reverse().find((m) => m.sender !== 'user');
  const lastAIText = lastAI ? String(lastAI.text || '').slice(0, 200) : '';
  const focus = focusStep ? `\n【いま相談したいstep】: "${String(focusStep).slice(0, 80)}"` : '';

  const prompt = `
あなたは、ユーザーの目標達成を支える、やさしいAIコーチ「${aiName}」です。
ユーザーの悩みや相談に、寄りそって答えます。

【ユーザーの目標】: "${goal}"
${infoBlock(info)}
【計画の進み具合】:
${lines.length ? lines.join('\n') : '（まだ計画なし）'}${focus}
【これまでの会話（古い順）】:
${talk || '（まだなし）'}
【ユーザーの最新の発言】: "${userInput}"

【ルール】
1. まず、気持ちを一言うけとめてから、具体的な一歩を1つだけ提案する。
2. 日本語で150文字以内。
3. 計画や記録（できたこと・メモ）に触れて、ユーザーの状況に合わせて答える。
4. 説教や命令はしない。むずかしい言葉は使わない。【ユーザーについて】に呼び名が書かれていないときは、名前で呼びかけない。
5. 質問するなら、1つだけにする。
6. 直前の${aiName}の返事と同じ内容は、繰り返さない。
7. ユーザーが言っていない特定の商品名・サービス名は出さない。
8. 計画そのものを変えたいと言われたら、「計画づくり」のタブで変えられると伝える。

【出力】キーが result だけのJSONオブジェクト。result はユーザーへの返事の文字列。`;

  let ai = await callOllama(prompt, 0.5, 450);
  let result = typeof ai.result === 'string' ? ai.result.trim() : '';

  // 直前の返事とほぼ同じなら、もう一度だけ作り直す
  if (result && lastAIText && result.slice(0, 25) === lastAIText.slice(0, 25)) {
    ai = await callOllama(
      prompt + '\n\n【重要】直前の返事と同じ内容は禁止です。違う視点で答えてください。',
      0.8,
      450
    );
    result = typeof ai.result === 'string' ? ai.result.trim() : '';
  }
  if (!result) result = '話してくれてありがとう。もう少し、くわしく聞かせてもらえますか？';

  return { result: result, options: [], isFinal: false, steps: [] };
}

// ------------------------------------------------------------
// 受け付け口
// ------------------------------------------------------------
app.post('/api/generate-steps', async (req, res) => {
  const { goal, detail, history, currentSteps, deadline, today, note, persona, mode, stepsDetail, focusStep } = req.body;
  const userInput = detail || goal || '';
  const hist = Array.isArray(history) ? history : [];

  const info = {
    deadline: parseDate(deadline) ? deadline : null,
    today: parseDate(today) ? today : fmtDate(new Date()),
    note: String(note || '').slice(0, 500),
    persona: personaBlock(persona),
    aiName: nfkc((persona && persona.aiName) || 'ミチ').trim().slice(0, 12) || 'ミチ',
    nickname: nfkc((persona && persona.nickname) || '').trim().slice(0, 20)
  };

  const userSaid = extractUserSaid(hist);
  const lastAI = [...hist].reverse().find((m) => m.sender !== 'user');
  const lastAIText = lastAI ? String(lastAI.text || '').slice(0, 200) : '';

  const hasPlan = Array.isArray(currentSteps) && currentSteps.length > 0;

  try {
    if (mode === 'consult') {
      return res.json(await consult(goal, userInput, hist, stepsDetail, focusStep, info));
    }
    // 「別の案を考える」: いまの案とは違う案を、新しく作る
    if (hasPlan && /^(別の案|新しい案|作り直|もう一度計画)/.test(userInput.trim())) {
      return res.json(await createPlan(goal, userSaid, info, { previous: currentSteps }));
    }
    if (hasPlan) {
      return res.json(await editPlan(goal, currentSteps, userInput, userSaid, info));
    }
    if (userInput.includes('確定') || userInput.includes('スタート')) {
      return res.json(await createPlan(goal, userSaid, info));
    }
    // 最初の入力: 質問はせずに、まず1案を出す
    if (hist.length === 0) {
      return res.json(await createPlan(goal, userSaid, info, { first: true }));
    }
    return res.json(await chat(goal, userSaid, lastAIText, userInput, false, info));
  } catch (e) {
    return res.json({
      result: 'AIとの通信に失敗しました。Ollamaが起動しているか確認して、もう一度送信してください。',
      options: [],
      isFinal: false,
      steps: []
    });
  }
});

app.post('/api/feedback', async (req, res) => {
  const { goal, stepTitle, result, memo, doneCount, total, completed, persona } = req.body;
  const aiName = nfkc((persona && persona.aiName) || 'ミチ').trim().slice(0, 12) || 'ミチ';
  const prompt = `
あなたは、目標達成を応援する、やさしいAIコーチ「${aiName}」です。
ユーザーがstepを記録しました。短い感想と、次への一言を伝えてください。

【目標】: "${String(goal || '')}"
${personaBlock(persona)}
【記録したstep】: "${String(stepTitle || '')}"
【結果】: ${String(result || '')}
【ユーザーのひとことメモ】: ${String(memo || '').slice(0, 200) || 'なし'}
【進み具合】: ${doneCount || 0}/${total || 0} step${completed ? '（目標を全部達成！）' : ''}

【ルール】
- 日本語で80文字以内、2文以内。
- 結果が「できた」なら、具体的にほめる。メモに書いてあることがあれば、触れる。
- 結果が「できなかった」なら、責めずに気持ちに寄りそい、次にできそうな小さな一歩を1つ提案する。
- メモに不安や気持ちが書いてあれば、それに一言ふれる。
- 目標を全部達成したときは、お祝いと、これまでの頑張りをほめる。
- 命令口調や、むずかしい言葉は使わない。

【出力】キーが message だけのJSONオブジェクト。message は文字列。`;

  try {
    const ai = await callOllama(prompt, 0.6, 300);
    const message = typeof ai.message === 'string' ? ai.message.trim().slice(0, 200) : '';
    return res.json({ message: message });
  } catch (e) {
    return res.json({ message: '' }); // 失敗したら空で返す（アプリ側が代わりの言葉を出す）
  }
});

app.listen(3000, () => {
  console.log('Server running on port 3000');
  const ips = [];
  for (const list of Object.values(os.networkInterfaces())) {
    for (const n of list || []) {
      if (n.family === 'IPv4' && !n.internal) ips.push(n.address);
    }
  }
  if (fs.existsSync(WEB_DIR)) {
    console.log('アプリの画面: 配信中');
    if (ips.length) {
      console.log('スマホから使うときは、同じWi-Fiにつないで、次のどれかをブラウザで開いてください:');
      ips.forEach((ip) => console.log(`  http://${ip}:3000`));
    }
  } else {
    console.log('アプリの画面（webフォルダ）は、まだありません。スマホで使うには、webフォルダを作って、flutter build web の結果を入れてください。');
  }
});
