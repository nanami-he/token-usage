// Token Usage: a native Mac app for ccusage data.
// Resources/refresh.js writes data.json; this file draws it. It refreshes only on request (and once on first launch).
// Every visible string goes through L("中文", "English").
import SwiftUI
import Charts

// Everything the app keeps lives here. TOKEN_USAGE_DATA points it at another folder (the demo uses this).
let dir = ProcessInfo.processInfo.environment["TOKEN_USAGE_DATA"].map { URL(fileURLWithPath: $0) }
  ?? URL.applicationSupportDirectory.appending(path: "TokenUsage")

func isZh() -> Bool {
  let v = UserDefaults.standard.string(forKey: "lang") ?? "auto"
  return (v == "auto" ? Locale.preferredLanguages.first ?? "en" : v).hasPrefix("zh")
}
nonisolated(unsafe) var zh = isZh()
func L(_ cn: String, _ en: String) -> String { zh ? cn : en }
let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]


let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Token Usage"
struct Model: Decodable {
  let name: String; let tokens: Double
  let label: String   // short name, computed once here: doing it while drawing made switching lag
  enum Key: String, CodingKey { case name, tokens }
  init(name: String, tokens: Double) { self.name = name; self.tokens = tokens; label = shortName(name) }
  init(from d: Decoder) throws {
    let c = try d.container(keyedBy: Key.self)
    self.init(name: try c.decode(String.self, forKey: .name), tokens: try c.decode(Double.self, forKey: .tokens))
  }
}
struct Scope: Decodable {
  let tokens, cost: Double
  let parts: [Double]   // input, output, cache write, cache read
  let allModels: [Model]; let vendors: [Vendor]   // merged and sorted once, when the data is read
  enum Key: String, CodingKey { case tokens, cost, models, parts }
  init(from d: Decoder) throws {
    let c = try d.container(keyedBy: Key.self)
    tokens = try c.decode(Double.self, forKey: .tokens); cost = try c.decode(Double.self, forKey: .cost)
    parts = try c.decode([Double].self, forKey: .parts)
    allModels = merged(try c.decode([Model].self, forKey: .models))
    vendors = grouped(allModels)
  }
}
struct Month: Decodable, Identifiable {
  let period: String; let tokens, cost: Double; let src: [String: [Double]]
  var projTokens, projCost: Double?   // only for a month still in progress
  var from: String?   // first month, when one bar covers several
  var id: String { period }
  var name: String {
    let ns = [from, period].compactMap { $0.flatMap { Int($0.suffix(2)) } }
    return zh ? ns.map(String.init).joined(separator: "–") + "月" : ns.map { monthNames[$0 - 1] }.joined(separator: "–")
  }
  func value(_ m: Metric) -> Double { m == .tokens ? tokens : cost }
  func part(_ who: String, _ m: Metric) -> Double { (src[who] ?? [0, 0])[m == .tokens ? 0 : 1] }
  func projected(_ m: Metric) -> Double? { m == .tokens ? projTokens : projCost }
}
struct Session: Decodable, Identifiable {
  let id, title, project, agent, machine, last: String; let tokens, cost: Double; let models: [Model]
  func value(_ m: Metric) -> Double { m == .tokens ? tokens : cost }
}
struct Sessions: Decodable { let count: Int; let rows: [Session] }
struct Machine: Decodable, Identifiable {
  let id, name: String
  var title: String { name.isEmpty ? L("本机", "This Mac") : name }
}
// machines.json: the other computers to read over SSH
struct Remote: Codable, Identifiable, Equatable { var id, name, ssh, system: String }
struct Usage: Decodable {
  let generated: String; let DAY, WEEK, MONTH, TOTAL: Scope; let MONTHS: [Month]
  let MACHINES: [Machine]; let SESSIONS: [String: Sessions]
}

enum Range: String, CaseIterable { case day, week, month, total
  var label: String { switch self { case .day: L("今日", "Today"); case .week: L("近 7 天", "7 Days"); case .month: L("本月", "Month"); case .total: L("累计", "All") } }
}
enum Metric: String, CaseIterable { case tokens, cost
  var label: String { self == .tokens ? L("用量", "Tokens") : L("金额", "Cost") }
}

struct Vendor: Identifiable { let name: String; let color: Color; var tokens = 0.0; var models: [Model] = []; var id: String { name } }

func hex(_ dark: Int, _ light: Int) -> Color {
  func c(_ h: Int) -> NSColor { NSColor(srgbRed: Double(h >> 16 & 255)/255, green: Double(h >> 8 & 255)/255, blue: Double(h & 255)/255, alpha: 1) }
  let d = c(dark), l = c(light)
  return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? d : l })
}
let bg = hex(0x070B08, 0xF8FAF7), ink = hex(0xE8F0EA, 0x17211B), dim = hex(0x8FA396, 0x5B6A61), hair = hex(0x1D2A21, 0xDDE4DE)
let green = hex(0x2BFF66, 0x0A8A3C)
let machineColors = [hex(0x22B455, 0x22A050), hex(0x3987E5, 0x2F78D6), hex(0xE0A03A, 0xC07F14), hex(0xA98BFF, 0x7C5CE0), hex(0xE0699A, 0xC94A80)]
let otherColor = hex(0x6B786F, 0x8A958D)
let vendorRules: [(String, [String], Color)] = [
  ("Claude", ["claude"], hex(0xD97757, 0xCF6540)), ("GPT", ["gpt", "codex"], hex(0xCFD6DA, 0x3F4A52)),
  ("DeepSeek", ["deepseek"], hex(0x5B85FF, 0x3F66E8)), ("MiMo", ["mimo"], hex(0xE0B93A, 0xB88C10)),
  ("MiniMax", ["minimax"], hex(0xFF5FB0, 0xD93A8C)), ("Gemini", ["gemini"], hex(0x3DDC84, 0x1FA562)),
  ("Qwen", ["qwen"], hex(0xA98BFF, 0x7C5CE0)),
]
func vendorOf(_ m: Model) -> (String, Color) {
  let n = m.name.lowercased()
  for r in vendorRules where r.1.contains(where: n.contains) { return (r.0, r.2) }
  return (L("其他", "Other"), otherColor)
}
nonisolated(unsafe) private var shortNames: [String: String] = [:]
func shortName(_ name: String) -> String {
  if let n = shortNames[name] { return n }
  let n = makeShortName(name); shortNames[name] = n; return n
}
func makeShortName(_ name: String) -> String {
    if name == "unknown" { return L("其他模型", "Other models") }
    var n = name.replacing(/^\[\w+\]\s*/, with: "").replacing(/\s*·\s*openclaw$/, with: "")
      .replacing(/^[\w.-]+\//, with: "").replacing(/:free$/, with: "")
    if n == n.lowercased(), n.contains("-") {
      n = n.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
    n = n.replacing(/^Mimo\b/, with: "MiMo").replacing(/^(?i:minimax)[- ]/, with: "MiniMax ").replacing(/^Deepseek\b/, with: "DeepSeek").replacing(/^Gpt\s/, with: "GPT-")
    n = n.replacing(/^Claude\s/, with: "")
    if let m = n.wholeMatch(of: /GPT-([\d.]+) (Sol|Astra|Luna|Terra)(.*)/) { return "\(m.2) \(m.1)\(m.3)" }
    if let m = n.wholeMatch(of: /Gemini ([\d.]+) (Neon|Helium|Hydrogen|Flash)(.*)/) { return "\(m.2) \(m.1)\(m.3)" }
    return n
}
func merged(_ list: [Model]) -> [Model] {
  var sum: [String: Model] = [:]
  for m in list { sum[m.label] = Model(name: sum[m.label]?.name ?? m.name, tokens: (sum[m.label]?.tokens ?? 0) + m.tokens) }
  return sum.values.sorted { $0.tokens > $1.tokens }
}
func grouped(_ list: [Model]) -> [Vendor] {
  var by: [String: Vendor] = [:]
  for m in list where m.tokens > 0 {
    let v = vendorOf(m)
    by[v.0, default: Vendor(name: v.0, color: v.1)].tokens += m.tokens
    by[v.0]!.models.append(m)
  }
  return by.values.sorted { $0.tokens > $1.tokens }
}

func num(_ v: Double, _ d: Int) -> String { v.formatted(.number.precision(.fractionLength(d)).locale(Locale(identifier: "en_US"))) }
func parts(_ n: Double) -> (String, String) {
  if !zh {
    for (d, u) in [(1e9, "B"), (1e6, "M"), (1e3, "K")] where n >= d { return (num(n/d, d < 1e9 && n/d >= 100 ? 0 : 1), u) }
    return (num(n, 0), "")
  }
  if n >= 1e8 { let v = n/1e8; return (num(v, v >= 100 ? 0 : 1), "亿") }
  if n >= 1e4 { return (num(n/1e4, 0), "万") }
  return (num(n, 0), "")
}
func tok(_ n: Double) -> String { let p = parts(n); return p.1.isEmpty ? p.0 : p.0 + (zh ? " " : "") + p.1 }
func usd(_ n: Double) -> String { "$" + num(n, n < 100 ? 2 : 0) }
func show(_ n: Double, _ m: Metric) -> String { m == .tokens ? tok(n) : usd(n) }
func pct(_ a: Double, _ b: Double) -> String { let p = b > 0 ? a/b*100 : 0; return p > 0 && p < 0.1 ? "<0.1%" : num(p, 1) + "%" }


@MainActor final class Store: ObservableObject {
  @Published var usage: Usage?
  @Published var busy = false
  @Published var note = ""       // shown next to the refresh button when something went wrong
  @Published var broken = ""
  @Published var hint = ""       // longer explanation, in the settings window
  @Published var remotes: [Remote] = []
  private var job: Process?
  private var loaded: Date?

  init() { remotes = (try? JSONDecoder().decode([Remote].self, from: Data(contentsOf: dir.appending(path: "machines.json")))) ?? [] }

  func load() {
    let f = dir.appending(path: "data.json")
    let t = (try? FileManager.default.attributesOfItem(atPath: f.path))?[.modificationDate] as? Date
    if usage != nil, t != nil, t == loaded { return }
    if let u = try? JSONDecoder().decode(Usage.self, from: Data(contentsOf: f)) { usage = u; loaded = t; broken = "" }
  }
  // Model and vendor names are computed while reading, so a language change reads the file again
  func relabel() { zh = isZh(); shortNames = [:]; loaded = nil; note = ""; load() }
  func stop() { if let j = job, j.isRunning { j.terminate() } }

  func add(_ m: Remote) { remotes.removeAll { $0.id == m.id }; remotes.append(m); save(); refresh() }
  func remove(_ m: Remote) { remotes.removeAll { $0.id == m.id }; save(); refresh(collect: false) }
  private func save() {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try? JSONEncoder().encode(remotes).write(to: dir.appending(path: "machines.json"), options: .atomic)
  }

  func refresh(collect: Bool = true) {
    guard !busy, let script = Bundle.main.path(forResource: "refresh", ofType: "js") else { return }
    busy = true; note = ""; broken = ""
    Task.detached {
      guard let node = findNode() else {
        return await self.finish(error: L("没找到 Node.js，先从 nodejs.org 装一个", "Node.js not found. Install it from nodejs.org"))
      }
      let p = Process(), out = Pipe(), err = Pipe()
      p.executableURL = URL(fileURLWithPath: node)
      p.arguments = [script, dir.path] + (collect ? [] : ["--summary"])
      var env = ProcessInfo.processInfo.environment
      env["PATH"] = (node as NSString).deletingLastPathComponent + ":" + (env["PATH"] ?? "") + ":/usr/bin:/bin:/usr/sbin:/sbin"
      p.environment = env; p.standardInput = FileHandle.nullDevice; p.standardOutput = out; p.standardError = err
      do { try p.run() } catch { return await self.finish(error: error.localizedDescription) }
      await MainActor.run { self.job = p }
      async let log = Task.detached { err.fileHandleForReading.readDataToEndOfFile() }.value
      let text = out.fileHandleForReading.readDataToEndOfFile()
      try? await log.write(to: dir.appending(path: "refresh.log"))
      p.waitUntilExit()
      struct Result: Decodable { let failed: [String]; let blocked: Bool }
      if p.terminationStatus == 0, let r = try? JSONDecoder().decode(Result.self, from: text) { await self.finish(failed: r.failed, blocked: r.blocked) }
      else { await self.finish(error: L("刷新失败，看 refresh.log", "Refresh failed. See refresh.log")) }
    }
  }
  private func finish(error: String? = nil, failed: [String] = [], blocked: Bool = false) {
    busy = false; job = nil
    if let error { note = error; if usage == nil { broken = error }; return }
    note = failed.isEmpty ? "" : failed.joined(separator: L("、", ", ")) + L(" 没连上，沿用上次的数", " offline, kept old data")
    hint = blocked && !failed.isEmpty ? L("连不上时，先看系统设置 › 隐私与安全性 › 本地网络里有没有允许 \(appName)，再点刷新。", "If a machine is on but cannot be reached, allow \(appName) in System Settings › Privacy & Security › Local Network, then refresh.") : ""
    load()
  }
}

// Apps do not get the shell's PATH: try the usual places, then ask the login shell (nvm, fnm, asdf).
func findNode() -> String? {
  let fm = FileManager.default
  for d in ["/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.local/bin", NSHomeDirectory() + "/.volta/bin"] where fm.isExecutableFile(atPath: d + "/node") { return d + "/node" }
  let p = Process(), out = Pipe()
  p.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
  p.arguments = ["-lic", "command -v node"]
  p.standardInput = FileHandle.nullDevice; p.standardOutput = out; p.standardError = FileHandle.nullDevice
  guard (try? p.run()) != nil else { return nil }
  let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
  return text.split(separator: "\n").map(String.init).last { $0.hasPrefix("/") && fm.isExecutableFile(atPath: $0) }
}

// Host names from ~/.ssh/config, to pick from when adding a machine
func sshHosts() -> [String] {
  let text = (try? String(contentsOfFile: NSHomeDirectory() + "/.ssh/config", encoding: .utf8)) ?? ""
  var seen = Set<String>()
  return text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
    .filter { $0.lowercased().hasPrefix("host ") }.flatMap { $0.dropFirst(5).split(separator: " ").map(String.init) }
    .filter { !$0.contains(where: { "*?!".contains($0) }) && $0 != "github.com" && seen.insert($0).inserted }
}


struct Swatch: View { let c: Color; var body: some View { RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 9, height: 9) } }

let topRow = 190.0

struct Overview: View {
  let s: Scope; let metric: Metric
  var body: some View {
    let p = parts(s.tokens)
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(zh ? p.0 : p.0 + p.1).font(.system(size: 52, weight: .bold)).monospacedDigit().foregroundStyle(green).textSelection(.enabled)
        Text(zh ? p.1 + " token" : "tokens").font(.system(size: 24, weight: .semibold)).foregroundStyle(dim)
      }.padding(.leading, -3)
      if metric == .cost { Text(L("折算 " + usd(s.cost), usd(s.cost) + " at API prices")).font(.system(size: 13)).foregroundStyle(dim).monospacedDigit() }
    }
    .frame(maxWidth: .infinity, alignment: .leading).frame(height: topRow)
    .help(num(s.tokens, 0) + L(" token；金额按 API 价折算，不是实际花的钱", " tokens. Cost is estimated at API prices, not what you paid."))
  }
}

struct ChartHead: View {
  let title: String; let legend: [(String, Color, String)]; let note: String
  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 10) {
      Text(title).fontWeight(.semibold)
      ForEach(legend, id: \.0) { l in
        HStack(alignment: .firstTextBaseline, spacing: 5) { Swatch(c: l.1); Text(l.0 + " " + l.2).foregroundStyle(dim) }
      }
      if !note.isEmpty { Text(note).foregroundStyle(dim) }
    }.font(.system(size: 13)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
  }
}

struct ChartTouch: View {
  let proxy: ChartProxy
  let hit: (String?, Double) -> String?
  @Binding var picked: String?
  @Binding var hover: String?
  @State private var muted: String?
  var body: some View {
    GeometryReader { geo in
      let o = proxy.plotFrame.map { geo[$0].origin } ?? .zero
      let at = { (p: CGPoint) in hit(proxy.value(atX: p.x - o.x), proxy.value(atY: p.y - o.y) ?? 0) }
      Rectangle().fill(.clear).contentShape(Rectangle())
        .onContinuousHover { ph in
          var h: String?
          if case .active(let p) = ph { h = at(p) }
          if h != muted { muted = nil }
          let new = muted == nil ? h : nil
          if new != hover { hover = new }
        }
        .onTapGesture { p in
          let h = at(p)
          if h == nil || h == picked { muted = h; hover = nil; picked = nil } else { muted = nil; picked = h }
        }
    }
    .task(id: hover) {
      while hover != nil, !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(300))
        let top = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
        if !NSApp.windows.contains(where: { $0.windowNumber == top }) { hover = nil }
      }
    }
  }
}

struct Monthly: View {
  let months: [Month]
  let machines: [(String, String, Color)]
  @Binding var metric: Metric
  @State private var picked: String?
  @State private var hover: String?

  var body: some View {
    let cur = months.first { $0.name == (hover ?? picked) }
    let total = cur?.value(metric) ?? months.reduce(0) { $0 + $1.value(metric) }
    let top = months.map { max($0.value(metric), $0.projected(metric) ?? 0) }.max() ?? 1
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        ChartHead(title: cur.map { ($0.period.prefix(4) == months.last?.period.prefix(4) ? "" : "\($0.period.prefix(4))" + L(" 年 ", " ")) + $0.name } ?? L("每月用量", "By month"),
                  legend: machines.count < 2 ? [] : machines.compactMap { w in
                    let v = cur?.part(w.1, metric) ?? months.reduce(0) { $0 + $1.part(w.1, metric) }
                    return v > 0 ? (w.0, w.2, cur == nil ? num(v / total * 100, 0) + "%" : show(v, metric)) : nil
                  },
                  note: compare(cur))
        Spacer()
        MetricPicker(metric: $metric)
      }
      Chart {
        ForEach(months) { m in
          ForEach(machines, id: \.1) { w in
            BarMark(x: .value("Month", m.name), y: .value(w.0, m.part(w.1, metric)), width: .ratio(0.56))
              .foregroundStyle(w.2)
              .opacity(cur == nil || cur?.id == m.id ? 1 : 0.35)
              .accessibilityLabel("\(m.name) \(w.0)").accessibilityValue(show(m.part(w.1, metric), metric))
          }
          if let p = m.projected(metric), p > m.value(metric) {
            BarMark(x: .value("Month", m.name), y: .value("Projected", p - m.value(metric)), width: .ratio(0.56)).foregroundStyle(.quaternary)
          }
          PointMark(x: .value("Month", m.name), y: .value("Total", max(m.value(metric), m.projected(metric) ?? 0))).opacity(0)
            .annotation(position: .top, spacing: 1) {
              Text(cap(m.value(metric))).font(.system(size: 11, weight: cur?.id == m.id ? .semibold : .regular)).monospacedDigit()
                .foregroundStyle(cur == nil || cur?.id == m.id ? ink : dim.opacity(0.6))
            }
        }
      }
      .chartYAxis(.hidden)
      .chartYScale(domain: 0...(top * 1.1))
      .chartXAxis { AxisMarks { _ in AxisValueLabel().font(.system(size: 11)).foregroundStyle(dim) } }
      .chartOverlay { proxy in
        ChartTouch(proxy: proxy, hit: { n, v in
          months.first { $0.name == n && v <= max($0.value(metric), $0.projected(metric) ?? 0) + top * 0.09 }?.name
        }, picked: $picked, hover: $hover)
      }
    }
  }
  func cap(_ v: Double) -> String {
    if !zh { return metric == .tokens ? tok(v) : (v >= 1e3 ? "$" + num(v/1e3, 1) + "K" : "$" + num(v, 0)) }
    return metric == .tokens ? num(v/1e8, v >= 1e9 ? 0 : 1) : (v >= 1e4 ? "$" + num(v/1e4, 1) + "万" : "$" + num(v, 0))
  }
  func compare(_ m: Month?) -> String {
    guard let m, let i = months.firstIndex(where: { $0.id == m.id }) else { return "" }
    guard i > 0, months[i-1].from == nil, months[i-1].value(metric) > 0 else { return "" }
    let p = m.projected(metric)
    let x = num((p ?? m.value(metric)) / months[i-1].value(metric), 1)
    if !zh { return (p == nil ? "" : "on track for ") + x + "× last month" }
    return (p == nil ? "上月的 " : "月末预计为上月的 ") + x + " 倍"
  }
}

struct Share: View {
  let s: Scope; let range: Range
  @Binding var picked: String?
  @State private var hover: String?
  @State private var moreModels = false

  var body: some View {
    let vs = s.vendors
    let focus = vs.first { $0.name == (hover ?? picked) }
    let sel = vs.first { $0.name == picked }
    let center = focus ?? vs.first
    let tiny = vs.filter { $0.tokens / s.tokens < 0.01 }
    let ring = tiny.count > 1 ? vs.filter { $0.tokens / s.tokens >= 0.01 } + [Vendor(name: "\u{0}", color: otherColor, tokens: tiny.reduce(0) { $0 + $1.tokens })] : vs
    VStack(alignment: .leading, spacing: 18) {
      HStack(alignment: .center, spacing: 28) {
        Chart(ring) { v in
          SectorMark(angle: .value("Tokens", max(v.tokens, s.tokens * 0.006)), innerRadius: .ratio(0.8), angularInset: 1.5)
            .cornerRadius(3).foregroundStyle(v.color)
            .opacity(focus == nil || focus?.name == v.name || (v.name == "\u{0}" && tiny.contains { $0.name == focus?.name }) ? 1 : 0.3)
        }
        .chartLegend(.hidden)
        .frame(width: 176, height: 176)
        .overlay {
          if let c = center {
            VStack(spacing: 1) {
              Text(focus == nil && vs.count > 1 ? L(c.name + " 最多", "Top: " + c.name) : c.name).font(.system(size: 11)).foregroundStyle(dim)
              Text(pct(c.tokens, s.tokens)).font(.system(size: 24, weight: .bold)).monospacedDigit()
            }.allowsHitTesting(false)
          }
        }
        VStack(spacing: 0) {
          ForEach(vs) { v in
            Button { picked = picked == v.name ? nil : v.name } label: {
              HStack(spacing: 8) {
                Swatch(c: v.color); Text(v.name); Spacer(minLength: 4)
                Text(tok(v.tokens)).foregroundStyle(dim)
                Text(pct(v.tokens, s.tokens)).fontWeight(.semibold).frame(width: 48, alignment: .trailing).padding(.leading, 2)
              }
              .font(.system(size: 13)).monospacedDigit().padding(.horizontal, 8).padding(.vertical, 3.5)
              .background(RoundedRectangle(cornerRadius: 6).fill(picked == v.name ? green.opacity(0.14) : ink.opacity(hover == v.name ? 0.06 : 0)))
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityAddTraits(picked == v.name ? .isSelected : [])
            .onHover { hover = $0 ? v.name : (hover == v.name ? nil : hover) }
          }
        }
      }.padding(.trailing, -8).frame(height: topRow)
      ranking(sel)
    }
    .onChange(of: range) { moreModels = false }
    .onChange(of: picked) { moreModels = false }
  }

  func ranking(_ sel: Vendor?) -> some View {
    let list = sel?.models ?? s.allModels, base = sel?.tokens ?? s.tokens, top = list.first?.tokens ?? 1
    return VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(sel.map { $0.name + L(" 模型排名", " models") } ?? L("模型排名", "Top models")).font(.system(size: 13, weight: .semibold))
        Text(L("\(list.count) 个", "\(list.count)")).font(.system(size: 13)).foregroundStyle(dim)
        Spacer()
        if moreModels { Button(L("收起", "Show Less")) { moreModels = false }.buttonStyle(.link).font(.system(size: 13)) }
        if sel != nil { Button(L("看全部", "Show All")) { picked = nil }.buttonStyle(.link).font(.system(size: 13)) }
      }
      GeometryReader { box in
        let cap = max(4, Int(box.size.height / 25))
        let fold = list.count > cap && !moreModels
        let shown = fold ? Array(list.prefix(cap - 1)) : list
        let rest = list.dropFirst(cap - 1)
        let pitch = fold ? box.size.height / CGFloat(cap) : 26
        let nameW = min(150, max(64, CGFloat(shown.map(\.label.count).max() ?? 0) * 7.4 + 4))
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(shown, id: \.name) { m in
              HStack(spacing: 10) {
                Text(m.label).lineLimit(1).truncationMode(.tail).frame(width: nameW, alignment: .leading).help(m.name)
                GeometryReader { g in
                  UnevenRoundedRectangle(bottomTrailingRadius: 3, topTrailingRadius: 3).fill(vendorOf(m).1)
                    .frame(width: max(2, g.size.width * m.tokens / top), height: 7).frame(maxHeight: .infinity)
                }
                numbers(m.tokens, base)
              }.frame(height: pitch).accessibilityElement(children: .combine)
            }
            if fold {
              Button { moreModels = true } label: {
                HStack(spacing: 10) {
                  Text(L("其余 \(rest.count) 个", "\(rest.count) More")); Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                  Spacer()
                  numbers(rest.reduce(0) { $0 + $1.tokens }, base)
                }.foregroundStyle(dim).frame(height: pitch).contentShape(Rectangle())
              }.buttonStyle(.plain)
            }
          }.font(.system(size: 13)).monospacedDigit().padding(.trailing, moreModels ? 12 : 0)
        }
        .scrollDisabled(fold)
        .scrollBounceBehavior(.basedOnSize)
        .id(range.rawValue + (sel?.name ?? "") + "\(moreModels)")
      }
    }
  }
  @ViewBuilder func numbers(_ v: Double, _ base: Double) -> some View {
    Text(tok(v)).frame(width: 66, alignment: .trailing)
    Text(pct(v, base)).foregroundStyle(dim).frame(width: 48, alignment: .trailing)
  }
}

struct Detail: View {
  let s: Scope; let range: Range; let list: Sessions; let machines: [(String, String, Color)]
  @Binding var metric: Metric
  @State private var open: String?
  @AppStorage("hideTitles") private var hideTitles = false

  var body: some View {
    let rows = list.rows.sorted { $0.value(metric) > $1.value(metric) }
    let top = max(rows.first?.value(metric) ?? 1, 0.01), base = metric == .tokens ? s.tokens : s.cost
    let sum = max(s.parts.reduce(0, +), 1)
    VStack(alignment: .leading, spacing: 22) {
      HStack(alignment: .top, spacing: 0) {
        ForEach([(L("重读上下文", "Cache read"), 3), (L("存进缓存", "Cache write"), 2), (L("新输入", "Input"), 0), (L("模型写出来的", "Output"), 1)], id: \.0) { n, i in
          VStack(alignment: .leading, spacing: 3) {
            Text(n).foregroundStyle(dim)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
              Text(tok(s.parts[i])).font(.system(size: 24, weight: .bold))
              Text(pct(s.parts[i], sum)).foregroundStyle(dim)
            }
          }.frame(maxWidth: .infinity, alignment: .leading)
        }
      }.font(.system(size: 13)).monospacedDigit()
      VStack(alignment: .leading, spacing: 8) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Text(L("会话排行", "Top sessions")).font(.system(size: 13, weight: .semibold))
          Text(num(Double(list.count), 0) + L(" 个", "") + (list.count > rows.count ? L("，列前 \(rows.count)", ", showing \(rows.count)") : "")).font(.system(size: 13)).foregroundStyle(dim)
          Button { hideTitles.toggle() } label: { Image(systemName: hideTitles ? "eye.slash" : "eye").font(.system(size: 12)).foregroundStyle(dim).frame(width: 24, height: 20).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(hideTitles ? L("显示会话标题", "Show Session Titles") : L("隐藏会话标题", "Hide Session Titles")).accessibilityLabel(hideTitles ? L("显示会话标题", "Show Session Titles") : L("隐藏会话标题", "Hide Session Titles"))
          Spacer()
          MetricPicker(metric: $metric)
        }
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
              Button { open = open == r.id ? nil : r.id } label: { row(r, i + 1, top, base) }.buttonStyle(.plain)
            }
          }.padding(.horizontal, 8)
        }
        .scrollIndicators(.never).padding(.horizontal, -8)
        .id(range.rawValue + metric.rawValue)
        .onChange(of: range) { open = nil }
      }
    }
    .padding(.horizontal, 28)
  }

  func row(_ r: Session, _ rank: Int, _ top: Double, _ base: Double) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 14) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          if hideTitles {
            Text(L("会话 \(rank)", "Session \(rank)")).foregroundStyle(dim)
          } else {
            Text(r.title.isEmpty ? L("没有标题", "Untitled") : r.title).foregroundStyle(r.title.isEmpty ? dim : ink).lineLimit(1).truncationMode(.tail).help(r.title)
            if !r.project.isEmpty { Text(r.project).foregroundStyle(dim).font(.system(size: 11)).lineLimit(1).layoutPriority(-1) }
          }
        }.frame(maxWidth: 420, alignment: .leading)
        GeometryReader { g in
          UnevenRoundedRectangle(bottomTrailingRadius: 3, topTrailingRadius: 3).fill(r.models.first.map { vendorOf($0).1 } ?? otherColor)
            .frame(width: max(2, g.size.width * r.value(metric) / top), height: 7).frame(maxHeight: .infinity)
        }
        HStack(spacing: 10) {
          Text(show(r.value(metric), metric)).frame(width: 66, alignment: .trailing)
          Text(pct(r.value(metric), base)).foregroundStyle(dim).frame(width: 48, alignment: .trailing)
        }
        Text(r.agent).foregroundStyle(dim).lineLimit(1).frame(width: 84, alignment: .leading).padding(.leading, 10)
        if machines.count > 1, let m = machines.first(where: { $0.1 == r.machine }) {
          HStack(spacing: 6) { Swatch(c: m.2); Text(m.0).foregroundStyle(dim).lineLimit(1) }.frame(width: 84, alignment: .leading)
        }
        Text(day(r.last)).foregroundStyle(dim).frame(width: 40, alignment: .trailing)
      }.frame(height: 20)
      if open == r.id {
        HStack(spacing: 16) {
          ForEach(r.models.filter { $0.tokens > 0 }, id: \.name) { m in
            HStack(spacing: 6) { Swatch(c: vendorOf(m).1); Text(m.label); Text(tok(m.tokens)).foregroundStyle(dim) }
          }
        }.padding(.bottom, 4)
      }
    }
    .font(.system(size: 13)).monospacedDigit().padding(.vertical, 4).padding(.horizontal, 8)
    .background(RoundedRectangle(cornerRadius: 6).fill(ink.opacity(open == r.id ? 0.07 : 0)))
    .padding(.horizontal, -8).contentShape(Rectangle())
  }
  func day(_ iso: String) -> String {
    guard let d = try? Date(iso, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: iso.contains("."))) else { return String(iso.dropFirst(5).prefix(5)) }
    let c = Calendar.current.dateComponents([.month, .day], from: d); return "\(c.month!)/\(c.day!)"
  }
}

struct MetricPicker: View {
  @Binding var metric: Metric
  var body: some View {
    Picker(L("看什么", "Metric"), selection: $metric) { ForEach(Metric.allCases, id: \.self) { Text($0.label) } }
      .pickerStyle(.segmented).labelsHidden().fixedSize().tint(hex(0x3A473E, 0xC6D1C9))
  }
}

struct Root: View {
  @ObservedObject var store: Store
  @AppStorage("range") private var range = Range.month.rawValue
  @State private var vendor: String?
  @State private var metric = Metric.tokens
  @AppStorage("page") private var page = "overview"
  @AppStorage("light") private var light = false
  @AppStorage("userName") private var userName = ""

  var subtitle: String {
    if store.busy { return L("正在统计，大约 1 分钟", "Refreshing, about a minute") }
    if !store.note.isEmpty { return store.note }
    return store.usage.map { zh ? "更新于 " + $0.generated.dropFirst(5) + "，数据来自 ccusage" : $0.generated.dropFirst(5) + " · Data from ccusage" } ?? ""
  }
  var body: some View {
    Group {
      if let u = store.usage {
        let r = Range(rawValue: range) ?? .month
        let s = [Range.day: u.DAY, .week: u.WEEK, .month: u.MONTH, .total: u.TOTAL][r]!
        let ms = u.MACHINES.enumerated().map { ($1.title, $1.id, machineColors[$0 % machineColors.count]) }
        if page == "details" {
          let key = [Range.day: "DAY", .week: "WEEK", .month: "MONTH", .total: "TOTAL"][r]!
          Detail(s: s, range: r, list: u.SESSIONS[key] ?? Sessions(count: 0, rows: []), machines: ms, metric: $metric).padding(.top, 14).padding(.bottom, 20)
        } else { HStack(spacing: 0) {
          VStack(alignment: .leading, spacing: 14) { Overview(s: s, metric: metric); Monthly(months: u.MONTHS, machines: ms, metric: $metric) }
            .padding(.horizontal, 28).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
          Rectangle().fill(hair).frame(width: 1)
          Share(s: s, range: r, picked: $vendor).padding(.horizontal, 28).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }.padding(.top, 14).padding(.bottom, 20) }
      } else {
        if store.broken.isEmpty { ProgressView(L("正在统计，第一次大约 1 分钟", "Counting your usage. The first time takes about a minute.")).frame(maxWidth: .infinity, maxHeight: .infinity) }
        else { ContentUnavailableView(store.broken, systemImage: "chart.bar") }
      }
    }
    .frame(minWidth: 980, minHeight: 540)
    .foregroundStyle(ink).tint(green)
    .background(bg.ignoresSafeArea())
    .preferredColorScheme(light ? .light : .dark)
    .toolbarBackground(.hidden, for: .windowToolbar)
    .navigationTitle(L("用量", "Usage")).toolbar(removing: .title)
    .toolbar {
      ToolbarItem(placement: .navigation) {
        Picker(L("页面", "Page"), selection: $page) { Text(L("总览", "Overview")).tag("overview"); Text(L("详情", "Details")).tag("details") }.pickerStyle(.segmented).labelsHidden()
      }
      ToolbarItem(placement: .principal) {
        Picker(L("时间范围", "Range"), selection: $range) { ForEach(Range.allCases, id: \.rawValue) { Text($0.label).tag($0.rawValue) } }
          .pickerStyle(.segmented).labelsHidden()
      }
      ToolbarItem(placement: .primaryAction) {
        let who = store.busy || !store.note.isEmpty || store.usage == nil ? "" : userName.trimmingCharacters(in: .whitespaces)
        HStack(spacing: 4) {
          if !who.isEmpty { Text(who + (zh ? "" : " ·")).fontWeight(.medium).foregroundStyle(ink).truncationMode(.tail) }
          Text(subtitle).foregroundStyle(dim).layoutPriority(1)
        }
        .font(.system(size: 11)).monospacedDigit().lineLimit(1)
        .frame(width: userName.isEmpty ? 222 : 320, alignment: .trailing).padding(.trailing, 4).help([who, subtitle].filter { !$0.isEmpty }.joined(separator: " "))
      }.plainOnGlass()
      ToolbarItem(placement: .primaryAction) {
        Button { light.toggle() } label: { Label(light ? L("换成深色", "Switch to Dark") : L("换成浅色", "Switch to Light"), systemImage: light ? "moon" : "sun.max") }
          .help(light ? L("换成深色", "Switch to Dark") : L("换成浅色", "Switch to Light"))
      }
      ToolbarItem(placement: .primaryAction) {
        SettingsLink { Label(L("设置", "Settings"), systemImage: "gearshape") }.help(L("设置（⌘,）", "Settings (⌘,)"))
      }
      ToolbarItem(placement: .primaryAction) {
        Button { store.refresh() } label: {
          if store.busy { ProgressView().controlSize(.small) } else { Label(L("刷新", "Refresh"), systemImage: "arrow.clockwise") }
        }.disabled(store.busy).help(L("重新统计各台机器的用量（⌘R）", "Recount usage on every machine (⌘R)"))
      }
    }
    .onAppear { store.load(); if store.usage == nil { store.refresh() } }   // first launch counts by itself
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in if !store.busy { store.load() } }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in store.stop() }
  }
}

extension ToolbarContent {
  @ToolbarContentBuilder func plainOnGlass() -> some ToolbarContent {
    if #available(macOS 26, *) { sharedBackgroundVisibility(.hidden) } else { self }
  }
}

struct AddMachine: View {
  @ObservedObject var store: Store
  @Environment(\.dismiss) private var dismiss
  @State private var host = ""
  @State private var name = ""
  @State private var system = "unix"
  private let hosts = sshHosts()
  var body: some View {
    let ssh = host.trimmingCharacters(in: .whitespaces)
    Form {
      Section {
        if !hosts.isEmpty {
          Picker(L("从 SSH 配置里选", "From SSH config"), selection: $host) {
            Text(L("选一台", "Choose")).tag("")
            ForEach(hosts, id: \.self) { Text($0).tag($0) }
            if !host.isEmpty, !hosts.contains(host) { Text(host).tag(host) }
          }
        }
        TextField(L("SSH 地址", "SSH host"), text: $host, prompt: Text(verbatim: "user@mac-mini.local"))
        TextField(L("显示名", "Name"), text: $name, prompt: Text(ssh.isEmpty ? "Mac mini" : ssh))
        Picker(L("系统", "System"), selection: $system) { Text(L("Mac 或 Linux", "Mac or Linux")).tag("unix"); Text("Windows").tag("windows") }
      } footer: {
        Text(L("那台电脑要装了 Node.js，并且能用密钥登录（不用输密码）。", "That computer needs Node.js, and SSH login with a key (no password prompt).")).font(.system(size: 11)).foregroundStyle(.secondary)
      }
    }
    .formStyle(.grouped).frame(width: 400).fixedSize(horizontal: false, vertical: true)
    .toolbar {
      ToolbarItem(placement: .cancellationAction) { Button(L("取消", "Cancel")) { dismiss() } }
      ToolbarItem(placement: .confirmationAction) {
        Button(L("添加", "Add")) {
          let n = name.trimmingCharacters(in: .whitespaces)
          store.add(Remote(id: ssh, name: n.isEmpty ? ssh : n, ssh: ssh, system: system)); dismiss()
        }.disabled(ssh.isEmpty || ssh.hasPrefix("-") || ssh == "local" || store.busy)
      }
    }
  }
}

struct Preferences: View {
  @ObservedObject var store: Store
  @AppStorage("lang") private var lang = "auto"
  @AppStorage("light") private var light = false
  @AppStorage("userName") private var userName = ""
  @AppStorage("hideTitles") private var hideTitles = false
  @State private var adding = false
  var body: some View {
    Form {
      TextField(L("用户名", "Your name"), text: $userName, prompt: Text(L("选填，显示在右上角", "Optional, shown at the top right")))
      Picker(L("语言", "Language"), selection: Binding(get: { lang }, set: { lang = $0; store.relabel() })) {
        Text(L("跟随系统", "System")).tag("auto"); Text("English").tag("en"); Text("中文").tag("zh")
      }
      Picker(L("外观", "Appearance"), selection: $light) { Text(L("深色", "Dark")).tag(false); Text(L("浅色", "Light")).tag(true) }
      Toggle(L("隐藏会话标题", "Hide session titles"), isOn: $hideTitles)
      Section {
        LabeledContent(L("本机", "This Mac")) { Text(L("自动统计", "Automatic")) }
        ForEach(store.remotes) { m in
          LabeledContent {
            Button { store.remove(m) } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
              .help(L("移除", "Remove")).accessibilityLabel(L("移除 ", "Remove ") + m.name).disabled(store.busy)
          } label: { Text(m.name); if m.name != m.ssh { Text(m.ssh) } }
        }
        Button(L("添加机器…", "Add Machine…")) { adding = true }.disabled(store.busy)
      } header: { Text(L("机器", "Machines")) } footer: {
        if !store.note.isEmpty { Text(store.note + (store.hint.isEmpty ? "" : "\n" + store.hint)).font(.system(size: 11)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
      }
    }
    .sheet(isPresented: $adding) { AddMachine(store: store) }
    .formStyle(.grouped).frame(width: 420).fixedSize()
    .preferredColorScheme(light ? .light : .dark)
  }
}

final class Delegate: NSObject, NSApplicationDelegate {
  func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
}

@main struct TokenUsageApp: App {
  @NSApplicationDelegateAdaptor(Delegate.self) var d
  @StateObject private var store = Store()
  @AppStorage("lang") private var lang = "auto"
  var body: some Scene {
    Window(L("用量", "Usage"), id: "main") { Root(store: store).id(lang) }
      .defaultSize(width: 1100, height: 640)
      .commands { CommandGroup(replacing: .newItem) { Button(L("刷新", "Refresh")) { store.refresh() }.keyboardShortcut("r").disabled(store.busy) } }
    Settings { Preferences(store: store).id(lang) }
  }
}
