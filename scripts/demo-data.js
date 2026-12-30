// Writes made-up history and sessions. Nothing here is real usage.
const fs = require('fs'), path = require('path'), dir = process.argv[2];
fs.mkdirSync(dir, { recursive: true });
let seed = 7; const rnd = () => (seed = seed * 16807 % 2147483647) / 2147483647;
const pad = n => String(n).padStart(2, '0'), ymd = d => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
const now = new Date(), ago = n => new Date(now.getFullYear(), now.getMonth(), now.getDate() - n);
const sources = { local: 1, mini: 0.45, 'desk/win': 0.3 };
const models = [['claude-opus-5-5', 5], ['claude-sonnet-5-5', 3], ['claude-haiku-5-5', 0.6], ['gpt-5.5', 2.2], ['gpt-5.4', 0.8], ['gemini-3-pro', 0.7], ['deepseek-v4-pro', 0.4], ['qwen3-coder', 0.1]];
const split = t => [t * 0.01, t * 0.004, t * 0.036, t * 0.95].map(Math.round);
const history = {}, sessions = {};
for (const [key, w] of Object.entries(sources)) {
  history[key] = {};
  for (let i = 0; i < 240; i++) {
    const d = ago(i); if (rnd() < (d.getDay() % 6 ? 0.08 : 0.55)) continue;
    const day = history[key][ymd(d)] = {};
    for (const [m, mw] of models) if (rnd() < 0.8) { const t = mw * w * 4e6 * (1.3 - i / 240) * (0.4 + rnd()); day[m] = [...split(t), t * 6e-7]; }
  }
  const titles = ['Fix flaky checkout test', 'Migrate API to v2', 'Refactor auth middleware', 'Add dark mode', 'Investigate slow query', 'Write release notes', 'Port parser to Rust', 'Clean up CI pipeline', 'Design onboarding flow', 'Upgrade dependencies', 'Debug memory leak', 'Add CSV export'];
  const projects = ['storefront', 'api', 'docs', 'mobile'];
  const rows = titles.map((title, i) => {
    const [m] = models[Math.floor(rnd() * 4)], tokens = Math.round(w * 6e8 / (i + 1.5) * (0.6 + rnd()));
    return { id: String(i), agent: m.startsWith('gpt') ? 'codex' : 'claude', title, project: projects[Math.floor(rnd() * 4)], tokens, cost: tokens * 6e-7, last: ago(Math.floor(rnd() * i * 6)).toISOString(), models: [[m, tokens]] };
  });
  const S = k => ({ count: Math.max(4, Math.round(rows.length * k)), rows: rows.map(r => ({ ...r, tokens: r.tokens * k, cost: r.cost * k, models: r.models.map(([n, t]) => [n, t * k]) })).slice(0, k < 0.1 ? 4 : 12) });
  sessions[key] = { day: ymd(now), DAY: S(0.02), WEEK: S(0.12), MONTH: S(0.4), TOTAL: S(1) };
}
const put = (f, v) => fs.writeFileSync(path.join(dir, f), JSON.stringify(v));
put('machines.json', [{ id: 'mini', name: 'Mac mini', ssh: 'mini', system: 'unix' }, { id: 'desk', name: 'PC', ssh: 'desk', system: 'windows' }]);
put('history.json', history); put('sessions.json', sessions);
