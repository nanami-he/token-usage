// Runs on each machine: refresh.js pipes it into `node -`, so nothing has to be installed there but Node.
// Works on macOS, Linux, WSL and Windows with built-in modules only. Reads logs, writes nothing.
const fs = require('fs'), os = require('os'), path = require('path'), { execFile } = require('child_process');
const O = globalThis.OPT, home = os.homedir(), win = process.platform === 'win32';
const TOP = 80;

const cc = (...a) => new Promise((ok, no) => {
  const env = O.codexHomes ? { ...process.env, CODEX_HOME: O.codexHomes } : process.env;
  execFile(win ? 'npx.cmd' : 'npx', ['-y', 'ccusage@20', ...(O.codexHomes ? ['codex'] : []), ...a, '--json'],
    { env, shell: win, maxBuffer: 1 << 29, windowsHide: true, timeout: 240000 },
    (e, out) => { if (e) return no(e); try { ok(JSON.parse(out)); } catch (x) { no(x); } });
});

const sum = m => (m.inputTokens||0) + (m.outputTokens||0) + (m.cacheCreationTokens||0) + (m.cacheReadTokens||0);
function trim(j) {
  const rows = (j.sessions || j.session || []).map(s => {
    const id = s.sessionId || s.period;
    const ms = s.modelBreakdowns ? s.modelBreakdowns.map(m => [m.modelName, sum(m)]) : Object.entries(s.models || {}).map(([n, m]) => [n, m.totalTokens || 0]);
    return { id, agent: s.agent || 'codex', tokens: s.totalTokens || 0, cost: Math.max(0, s.totalCost ?? s.costUSD ?? 0),
      parts: [s.inputTokens||0, s.outputTokens||0, s.cacheCreationTokens||0, s.cacheReadTokens||0],
      last: s.lastActivity || (s.metadata || {}).lastActivity || '', models: ms.sort((a, b) => b[1] - a[1]) };
  }).filter(r => r.tokens > 0).sort((a, b) => b.tokens - a.tokens);
  return { count: rows.length, tokens: rows.reduce((n, r) => n + r.tokens, 0), rows: rows.slice(0, TOP) };
}

// Logs can be hundreds of MB. The first prompt is at the start and titles are rewritten at the end, so read only those.
function ends(f) {
  if (f.endsWith('.zst')) {   // newer Codex compresses old logs; the start is enough
    const z = require('zlib'), fd = fs.openSync(f, 'r'), b = Buffer.alloc(1 << 20);
    try { return z.zstdDecompressSync(b.subarray(0, fs.readSync(fd, b, 0, b.length, 0)), { finishFlush: z.constants.ZSTD_e_flush }).subarray(0, 1 << 21).toString('utf8').split('\n'); }
    finally { fs.closeSync(fd); }
  }
  const K = 1 << 19, n = fs.statSync(f).size, fd = fs.openSync(f, 'r');
  try {
    const rd = (p, l) => { const b = Buffer.alloc(l); return b.subarray(0, fs.readSync(fd, b, 0, l, p)).toString('utf8'); };
    return (n <= 2 * K ? rd(0, n) : rd(0, K) + '\n' + rd(n - K, K)).split('\n');
  } finally { fs.closeSync(fd); }
}
const textOf = c => typeof c === 'string' ? c : Array.isArray(c) ? c.map(x => x.text || '').join('\n') : '';
const firstLine = us => {
  for (const u of us) { const t = u.replace(/<(\w[\w-]*)[^>]*>[\s\S]*?<\/\1>/g, ' ').replace(/\s+/g, ' ').trim(); if (t && !t.startsWith('<') && !t.startsWith('Caveat:') && !t.startsWith('# AGENTS.md')) return t.slice(0, 80); }
  return '';
};
function project(cwd) {
  if (!cwd) return '';
  const p = cwd.replace(/\\/g, '/').replace(/\/+$/, ''), h = home.replace(/\\/g, '/');
  if (p === h || /scratch-workspaces/.test(p)) return '';
  const w = p.match(/^(.*)\/\.(?:claude|codex)\/worktrees\//);
  return (w && !w[1].endsWith(h) ? w[1] : p).split('/').pop();
}
function describe(f) {
  let title = '', cwd = ''; const us = [];
  for (const l of ends(f)) {
    if (!/"cwd"|itle"|"summary"|"role":\s*"user"|"user_message"/.test(l)) continue;
    let o; try { o = JSON.parse(l); } catch { continue; }
    const q = o.payload || {};
    cwd = cwd || o.cwd || q.cwd || '';
    if (['custom-title', 'ai-title', 'summary'].includes(o.type)) title = o.customTitle || o.aiTitle || o.summary || title;
    if (o.type === 'user' && !o.isMeta) us.push(textOf(o.message && o.message.content));
    else if (q.type === 'message' && q.role === 'user') us.push(textOf(q.content));
    else if (q.type === 'user_message') us.push(q.message || '');
  }
  if (O.title) title = (us.join('\n').match(new RegExp(O.title)) || [title])[0].trim();
  return { title: title || firstLine(us), project: project(cwd) };
}
function claudeFiles() {
  const idx = {}, walk = d => { let es; try { es = fs.readdirSync(d, { withFileTypes: true }); } catch { return; }
    for (const e of es) { const p = path.join(d, e.name); if (e.isDirectory()) walk(p); else if (e.name.endsWith('.jsonl')) idx[e.name.slice(0, -6)] = p; } };
  for (const d of [process.env.CLAUDE_CONFIG_DIR, path.join(home, '.claude'), path.join(home, '.config', 'claude')]) if (d) walk(path.join(d, 'projects'));
  return idx;
}
function addTitles(sets) {
  const homes = (O.codexHomes || process.env.CODEX_HOME || path.join(home, '.codex')).split(',');
  const names = {};
  for (const h of homes) try { for (const l of fs.readFileSync(path.join(h, 'session_index.jsonl'), 'utf8').split('\n')) if (l) { const o = JSON.parse(l); names[o.id] = o.thread_name; } } catch {}
  const files = O.codexHomes ? {} : claudeFiles(), seen = {};
  for (const s of sets) for (const r of s.rows) {
    if (!seen[r.id]) {
      let d = { title: '', project: '' };
      try {
        if (r.agent === 'claude' && files[r.id]) d = describe(files[r.id]);
        if (r.agent === 'codex') {
          const f = homes.flatMap(h => [path.join(h, 'sessions', r.id + '.jsonl'), path.join(h, 'archived_sessions', path.basename(r.id) + '.jsonl')]).flatMap(f => [f, f + '.zst']).find(f => fs.existsSync(f));
          if (f) d = describe(f);
          d.title = (r.id.match(/[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}/g) || []).reverse().map(i => names[i]).find(Boolean) || d.title;
        }
      } catch {}
      seen[r.id] = d;
    }
    Object.assign(r, seen[r.id]);
  }
}

// The Claude desktop app's agent mode keeps its own logs, which ccusage does not read.
function desktopDays() {
  const days = {}, walk = d => { let es; try { es = fs.readdirSync(d, { withFileTypes: true }); } catch { return; }
    for (const e of es) { const p = path.join(d, e.name); if (e.isDirectory()) walk(p); else if (e.name === 'audit.jsonl') add(p); } };
  const add = f => {
    for (const l of fs.readFileSync(f, 'utf8').split('\n')) {
      if (!l.includes('"modelUsage"')) continue;
      let o; try { o = JSON.parse(l); } catch { continue; }
      const day = (o._audit_timestamp || '').slice(0, 10);
      if (o.type !== 'result' || !o.modelUsage || !day) continue;
      for (const [m, u] of Object.entries(o.modelUsage))
        plus(days, day, m.replace(/\[[^\]]*\]/g, ''), [u.inputTokens, u.outputTokens, u.cacheCreationInputTokens, u.cacheReadInputTokens, u.costUSD]);
    }
  };
  if (process.platform === 'darwin') walk(path.join(home, 'Library/Application Support/Claude/local-agent-mode-sessions'));
  return days;
}
function plus(days, day, model, v) {
  const t = (days[day] ||= {})[model] ||= [0, 0, 0, 0, 0];
  v.forEach((x, i) => t[i] += Math.max(0, x || 0));
}

(async () => {
  const daily = await cc('daily');   // on its own first: a first run downloads ccusage, and parallel installs collide
  const [all, month, week, day] = await Promise.all([cc('session'),
    ...[O.month, O.week, O.day].map(d => cc('session', '--since', d.replace(/-/g, '')))]);
  const S = { TOTAL: trim(all), MONTH: trim(month), WEEK: trim(week), DAY: trim(day) };
  addTitles(Object.values(S));
  const days = O.codexHomes ? {} : desktopDays();
  for (const e of daily.daily || []) {
    const ms = e.modelBreakdowns || Object.entries(e.models || {}).map(([modelName, m]) => ({ ...m, modelName,
      cost: m.costUSD ?? (e.totalTokens ? e.costUSD * m.totalTokens / e.totalTokens : 0) }));   // `ccusage codex` prices the day, not each model
    for (const m of ms) plus(days, e.period || e.date, m.modelName, [m.inputTokens, m.outputTokens, m.cacheCreationTokens, m.cacheReadTokens, m.cost]);
  }
  process.stdout.write('\n' + O.mark + JSON.stringify({ days, sessions: { day: O.day, ...S } }) + '\n');
})().catch(e => { console.error(String(e.message || e).slice(0, 300)); process.exitCode = 1; });
