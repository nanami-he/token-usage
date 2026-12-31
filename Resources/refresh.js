// Collects usage from this Mac and any machines the user added, then writes data.json for the app.
//   node refresh.js <data dir>             collect, then summarize
//   node refresh.js <data dir> --summary   summarize what is already on disk
// Prints one JSON line: { failed: [machine names that could not be read], blocked: maybe macOS local network privacy }
const fs = require('fs'), os = require('os'), path = require('path'), { spawn } = require('child_process');
const dir = process.argv[2], summaryOnly = process.argv.includes('--summary');
const MARK = '@@USAGE@@';

const file = f => path.join(dir, f);
const read = (f, fallback) => fs.existsSync(file(f)) ? JSON.parse(fs.readFileSync(file(f), 'utf8')) : fallback;
const write = (f, v) => { fs.writeFileSync(file(f + '.tmp'), JSON.stringify(v)); fs.renameSync(file(f + '.tmp'), file(f)); };
const pad = n => String(n).padStart(2, '0');
const ymd = d => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
const now = new Date(), today = ymd(now), month = today.slice(0, 7);
const weekStart = ymd(new Date(now.getFullYear(), now.getMonth(), now.getDate() - 6));

// extra.json is optional and written by hand; see "Extra logs" in the README.
const extra = read('extra.json', {});
const machines = [{ id: 'local', name: extra.name || '' }, ...read('machines.json', [])];
// A Windows PC can have logs on both sides: Windows itself and WSL.
const sourcesOf = m => m.id === 'local' ? [{ key: 'local' }, ...(extra.sources || []).map(s => ({ ...s, key: 'local/' + s.id, extra: true }))]
  : m.system === 'windows' ? [{ key: m.id + '/win', ssh: m.ssh, cmd: 'cmd /c "node -"' }, { key: m.id + '/wsl', ssh: m.ssh, cmd: 'wsl bash -lic "node -"', optional: true }]
  : [{ key: m.id, ssh: m.ssh, cmd: '$SHELL -lic "node -"' }];

function glob(p) {   // only a whole folder name can be *
  let found = [''];
  for (const part of p.replace(/^~/, os.homedir()).split('/').slice(1))
    found = found.flatMap(d => part !== '*' ? [d + '/' + part] : fs.existsSync(d) && fs.statSync(d).isDirectory() ? fs.readdirSync(d).map(n => d + '/' + n) : []);
  return found.filter(f => fs.existsSync(f));
}
// A JSON file some other tool writes: { daily: [{ date, model, input_tokens, output_tokens }] }
function readUsageFile(f) {
  const days = {};
  for (const r of JSON.parse(fs.readFileSync(f, 'utf8')).daily || []) if (r.date && r.model) {
    const v = (days[r.date] ||= {})[r.model] ||= [0, 0, 0, 0, 0];
    v[0] += r.input_tokens || 0; v[1] += r.output_tokens || 0;
  }
  return { days };
}

function collect(s) {
  const found = s.extra ? glob(s.codexHome || s.usageFile) : [];
  if (s.extra && !found.length) return Promise.reject(new Error('not found: ' + (s.codexHome || s.usageFile)));
  if (s.usageFile) return Promise.resolve(readUsageFile(found[0]));
  return new Promise((ok, no) => {
    if (s.ssh && s.ssh.startsWith('-')) return no(new Error('bad host name'));
    const p = s.ssh ? spawn('ssh', ['-o', 'ConnectTimeout=10', '-o', 'BatchMode=yes', s.ssh, s.cmd]) : spawn(process.execPath, ['-']);
    const out = []; let err = '';
    const timer = setTimeout(() => p.kill(), 300000);
    p.stdout.on('data', b => out.push(b)); p.stderr.on('data', b => err += b);
    p.on('error', no); p.stdin.on('error', () => {});
    p.on('close', () => {
      clearTimeout(timer);
      const text = Buffer.concat(out).toString('utf8'), i = text.lastIndexOf(MARK);   // shell startup files may print too
      try { ok(JSON.parse(text.slice(i + MARK.length).split('\n')[0])); }
      catch { no(new Error(err.trim().split('\n').pop() || 'no data came back')); }
    });
    p.stdin.end(`globalThis.OPT=${JSON.stringify({ day: today, week: weekStart, month: month + '-01', mark: MARK, codexHomes: found.join(','), title: s.title })};\n`
      + fs.readFileSync(path.join(__dirname, 'collect.js'), 'utf8'));
  });
}

// Tools delete old logs (Claude Code does so after 30 days by default), so days already counted are kept.
// history: { source: { day: { model: [input, output, cache write, cache read, cost, tokens of unknown kind] } } }
// Every source named "<machine>/..." counts for that machine, so older totals can be added by hand; a day may be just a month.
const tokens = v => v[0] + v[1] + v[2] + v[3] + (v[5] || 0);
function remember(history, key, days) {
  const h = history[key] ||= {};
  for (const [d, ms] of Object.entries(days)) for (const [m, v] of Object.entries(ms)) {
    const old = (h[d] ||= {})[m];
    if (!old || tokens(v) >= tokens(old)) h[d][m] = v;
  }
}

const cap = s => s.charAt(0).toUpperCase() + s.slice(1);
function pretty(raw) {
  const n = raw.replace(/^\[\w+\]\s*/, '');
  let x;
  if (x = n.match(/^claude-([a-z]+)-(\d+)(?:-(\d{1,2}))?(?:-\d{8})?(?:-([a-z]+))?$/)) return `Claude ${cap(x[1])} ${x[2]}${x[3] ? '.' + x[3] : ''}${x[4] ? ' ' + cap(x[4]) : ''}`;
  if (x = n.match(/^gpt-([\d.]+)((?:-[a-z]+)*)$/)) return 'GPT-' + x[1] + x[2].split('-').map(cap).join(' ');
  if (x = n.match(/^gemini-([\d.]+)((?:-[a-z]+)*)$/)) return 'Gemini ' + x[1] + x[2].split('-').map(cap).join(' ');
  return n;
}
const AGENT = { claude: 'Claude Code', codex: 'Codex', antigravity: 'Antigravity', gemini: 'Gemini CLI', opencode: 'OpenCode', openclaw: 'OpenClaw', copilot: 'Copilot' };

function summarize(history, sessions) {
  const rows = [];   // one per machine, day and model
  for (const m of machines) for (const [key, days] of Object.entries(history)) if (key.split('/')[0] === m.id)
    for (const [day, ms] of Object.entries(days)) for (const [model, v] of Object.entries(ms)) rows.push({ machine: m.id, day, model, v });

  const scope = keep => {
    const models = {}, parts = [0, 0, 0, 0]; let total = 0, cost = 0;
    for (const r of rows) if (keep(r.day)) {
      const n = pretty(r.model);
      models[n] = (models[n] || 0) + tokens(r.v);
      total += tokens(r.v); cost += r.v[4];
      parts.forEach((_, i) => parts[i] += r.v[i]);
    }
    return { tokens: total, cost, parts, models: Object.entries(models).map(([name, tokens]) => ({ name, tokens })) };
  };
  const daysInMonth = new Date(now.getFullYear(), now.getMonth() + 1, 0).getDate();
  const merge = extra.mergeMonths || [];   // [[first, last]]: months that can only be told apart together
  const barOf = p => (merge.find(([a, b]) => p >= a && p <= b) || [p]).at(-1);
  const MONTHS = [...new Set(rows.map(r => barOf(r.day.slice(0, 7))))].sort().slice(-12).map(period => {
    const src = Object.fromEntries(machines.map(m => [m.id, [0, 0]]));
    for (const r of rows) if (barOf(r.day.slice(0, 7)) === period) { src[r.machine][0] += tokens(r.v); src[r.machine][1] += r.v[4]; }
    const sum = i => Object.values(src).reduce((n, v) => n + v[i], 0);
    const from = (merge.find(([, b]) => b === period) || [])[0];
    const row = { period, from, tokens: sum(0), cost: sum(1), src };
    if (period === month && now.getDate() < daysInMonth) { const k = daysInMonth / now.getDate(); row.projTokens = row.tokens * k; row.projCost = row.cost * k; }
    return row;
  });

  const SESSIONS = {};
  for (const k of ['DAY', 'WEEK', 'MONTH', 'TOTAL']) {
    // A machine that was offline has an old list; its "today" is not today.
    const use = machines.flatMap(m => sourcesOf(m).map(s => ({ m, s, d: sessions[s.key] }))).filter(x => x.d && (k === 'TOTAL' || x.d.day === today));
    SESSIONS[k] = {
      count: use.reduce((n, x) => n + x.d[k].count, 0),
      rows: use.flatMap(x => x.d[k].rows.map(r => ({ ...r, id: x.s.key + '/' + r.id, machine: x.m.id, agent: x.s.name || AGENT[r.agent] || r.agent,
        models: r.models.slice(0, 4).map(([n, t]) => ({ name: pretty(n), tokens: t })) }))).sort((a, b) => b.tokens - a.tokens).slice(0, 60),
    };
  }
  write('data.json', {
    generated: `${today} ${pad(now.getHours())}:${pad(now.getMinutes())}`,
    MACHINES: machines.map(m => ({ id: m.id, name: m.name })), SESSIONS, MONTHS,
    DAY: scope(d => d === today), WEEK: scope(d => d >= weekStart && d <= today), MONTH: scope(d => d.startsWith(month)), TOTAL: scope(() => true),
  });
}

(async () => {
  fs.mkdirSync(dir, { recursive: true });
  const history = read('history.json', {}), sessions = read('sessions.json', {}), failed = [];
  let blocked = false;   // macOS answers "No route to host" until the app is allowed on the local network
  if (!summaryOnly) {
    await Promise.all(machines.map(async m => {
      const results = await Promise.all(sourcesOf(m).map(async s => {
        try { const r = await collect(s); remember(history, s.key, r.days); if (r.sessions) sessions[s.key] = r.sessions; return true; }
        catch (e) { console.error(`${s.key}: ${e.message}`); if (/No route to host/.test(e.message)) blocked = true; if (s.extra) { failed.push(s.name || s.id); return null; } return s.optional && !history[s.key] ? null : false; }
      }));
      if (results.includes(false)) { if (m.id === 'local') process.exitCode = 1; else failed.push(m.name); }
    }));
    if (process.exitCode) return;
    write('history.json', history); write('sessions.json', sessions);
  }
  summarize(history, sessions);
  console.log(JSON.stringify({ failed, blocked }));
})().catch(e => { console.error(e.stack); process.exitCode = 1; });
