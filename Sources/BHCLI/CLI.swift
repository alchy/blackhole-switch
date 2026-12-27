#if canImport(AudioCore)
import AudioCore
#endif
import Foundation
import AppKit

private let green = "\u{001B}[32m"
private let yellow = "\u{001B}[33m"
private let cyan = "\u{001B}[36m"
private let bold = "\u{001B}[1m"
private let dim = "\u{001B}[2m"
private let reset = "\u{001B}[0m"

private func formatPercent(_ vol: Float?) -> String {
    guard let v = vol else { return "—" }
    return "\(Int(round(v * 100))) %"
}

private func formatRate(_ rate: Double) -> String {
    guard rate > 0 else { return "" }
    if Int(rate) % 1000 == 0 {
        return "\(Int(rate) / 1000) kHz"
    }
    return String(format: "%.1f kHz", rate / 1000.0)
}

private func printStatus(_ snap: RoutingSnapshot) {
    print("")
    if snap.isBlackHoleEnabled {
        let outName = snap.activePhysicalOutput?.name ?? "?"
        let bhName = snap.blackHole?.name ?? "BlackHole"
        print("  BlackHole:         \(bold)\(green)● ZAPNUTO\(reset) \(dim)(\(outName) + \(bhName))\(reset)")
    } else {
        print("  BlackHole:         \(yellow)○ VYPNUTO\(reset) \(dim)(přímý výstup, klávesy hlasitosti fungují)\(reset)")
    }

    if let out = snap.activePhysicalOutput {
        let volStr = formatPercent(out.volume)
        let rateStr = formatRate(out.sampleRate)
        let muteStr = out.isMuted ? " [ZTLUMENO]" : ""
        print("  Výstup (poslech):  \(bold)\(out.name)\(reset) \(dim)(\(volStr)\(muteStr), \(rateStr))\(reset)")
    } else {
        print("  Výstup (poslech):  —")
    }

    if let inp = snap.activeInput {
        print("  Vstup (mikrofon):  \(bold)\(inp.name)\(reset) \(dim)(\(formatRate(inp.sampleRate)))\(reset)")
    } else {
        print("  Vstup (mikrofon):  —")
    }

    if snap.isBlackHoleEnabled, let bh = snap.blackHole {
        print("  \(cyan)↳ Tip pro nahrávání:\(reset) V Audacity / OBS vyber jako Vstup '\(bold)\(bh.name)\(reset)'.")
    }
    print("")
}

private func printDevices(_ snap: RoutingSnapshot) {
    print("\(bold)Dostupné výstupy (poslech):\(reset)")
    for (idx, dev) in snap.physicalOutputs.enumerated() {
        let active = (dev.uid == snap.activePhysicalOutput?.uid) ? "\(green)●\(reset)" : " "
        print("  \(active) [\(idx + 1)] \(dev.name) \(dim)(\(formatPercent(dev.volume)), \(formatRate(dev.sampleRate)))\(reset)")
    }
    print("")
    print("\(bold)Dostupné vstupy (mikrofon):\(reset)")
    for (idx, dev) in snap.inputs.enumerated() {
        let active = (dev.uid == snap.activeInput?.uid) ? "\(green)●\(reset)" : " "
        print("  \(active) [\(idx + 1)] \(dev.name) \(dim)(\(formatRate(dev.sampleRate)))\(reset)")
    }
    print("")
}

private func printHelp() {
    print("""
    \(bold)bh\(reset) – Rychlé přepínání BlackHole + sluchátek/reproduktorů

    \(bold)Použití:\(reset)
      bh                     Interaktivní menu v terminálu
      bh status (s)          Zobrazí aktuální stav a dostupná zařízení
      bh on [výstup]         Zapne BlackHole (poslech + BlackHole současně)
      bh off [výstup]        Vypne BlackHole (vrátí přímý výstup na sluchátka/reproduktory)
      bh toggle (t)          Přepne BlackHole zapnuto / vypnuto
      bh out <název>         Nastaví výstup pro poslech (např. 'bh out BSX' nebo 'bh out Speakers')
      bh in <název>          Nastaví systémový vstup / mikrofon (např. 'bh in MacBook')
      bh vol <0-100|+5|-5>   Nastaví hlasitost výstupu (funguje i při zapnutém BlackHole!)
      bh app                 Spustí ikonu v horní liště Macu (BlackHole Switch.app)
      bh help                Zobrazí tuto nápovědu
    """)
}

private func launchMenuBarApp() {
    let appPath = (NSHomeDirectory() as NSString).appendingPathComponent("Applications/BlackHole Switch.app")
    let url = URL(fileURLWithPath: appPath)
    if FileManager.default.fileExists(atPath: appPath) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = [url.path]
        try? proc.run()
        proc.waitUntilExit()
        print("\(green)✓\(reset) Spuštěna Menu Bar aplikace: \(appPath)")
    } else {
        print("Menu Bar aplikace nebyla nalezena na cestě: \(appPath)")
    }
}

private func prompt(_ text: String) -> String? {
    print(text, terminator: "")
    fflush(stdout)
    return readLine()?.trimmingCharacters(in: .whitespacesAndNewlines)
}

private func runInteractive() {
    let router = AudioRouter.shared
    while true {
        let snap = router.snapshot()
        print("\(bold)━━━ BlackHole Audio Switch ━━━\(reset)")
        printStatus(snap)

        let toggleLabel = snap.isBlackHoleEnabled
            ? "VYPNOUT BlackHole (vrátit přímý výstup)"
            : "ZAPNOUT BlackHole (poslech + BlackHole)"

        print("  \(bold)[1]\(reset) \(toggleLabel)")
        print("  \(bold)[2]\(reset) Vybrat výstup (sluchátka / reproduktory)")
        print("  \(bold)[3]\(reset) Vybrat vstup (systémový mikrofon)")
        print("  \(bold)[4]\(reset) Změnit hlasitost poslechu")
        print("  \(bold)[5]\(reset) Otevřít ikonu v horní liště (Menu Bar)")
        print("  \(bold)[q]\(reset) Konec")
        print("")

        guard let choice = prompt("Volba: "), !choice.isEmpty else { continue }
        if choice.lowercased() == "q" || choice == "0" {
            break
        }

        do {
            switch choice {
            case "1":
                let enabled = try router.toggleBlackHole()
                print(enabled ? "\n\(green)✓ BlackHole ZAPNUT\(reset)" : "\n\(yellow)✓ BlackHole VYPNUT\(reset)")
            case "2":
                print("")
                for (i, dev) in snap.physicalOutputs.enumerated() {
                    let mark = (dev.uid == snap.activePhysicalOutput?.uid) ? "\(green)●\(reset)" : " "
                    print("  \(mark) [\(i + 1)] \(dev.name) \(dim)(\(formatPercent(dev.volume)))\(reset)")
                }
                if let sel = prompt("Vyber číslo výstupu: "), let idx = Int(sel), idx >= 1, idx <= snap.physicalOutputs.count {
                    let target = snap.physicalOutputs[idx - 1]
                    try router.selectPhysicalOutput(queryOrUID: target.uid)
                    print("\n\(green)✓ Výstup přepnut na: \(target.name)\(reset)")
                }
            case "3":
                print("")
                for (i, dev) in snap.inputs.enumerated() {
                    let mark = (dev.uid == snap.activeInput?.uid) ? "\(green)●\(reset)" : " "
                    print("  \(mark) [\(i + 1)] \(dev.name)")
                }
                if let sel = prompt("Vyber číslo vstupu: "), let idx = Int(sel), idx >= 1, idx <= snap.inputs.count {
                    let target = snap.inputs[idx - 1]
                    try router.selectInput(queryOrUID: target.uid)
                    print("\n\(green)✓ Vstup přepnut na: \(target.name)\(reset)")
                }
            case "4":
                let cur = Int(round((snap.activePhysicalOutput?.volume ?? 0.5) * 100))
                if let valStr = prompt("Zadej hlasitost 0–100 % (aktuálně \(cur) %): "), let val = Float(valStr) {
                    try router.setPhysicalOutputVolume(val / 100.0)
                    print("\n\(green)✓ Hlasitost nastavena na \(Int(round(max(0, min(100, val))))) %\(reset)")
                }
            case "5":
                launchMenuBarApp()
            default:
                print("Neplatná volba.")
            }
        } catch {
            print("\nChyba: \(error.localizedDescription)")
        }
        print("")
    }
}

@main
struct BHCLI {
    static func main() {
        let router = AudioRouter.shared
        let args = Array(CommandLine.arguments.dropFirst())

        guard let cmd = args.first?.lowercased() else {
            runInteractive()
            return
        }

        let rest = args.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespaces)

        do {
            switch cmd {
            case "status", "s", "list", "ls":
                let snap = router.snapshot()
                printStatus(snap)
                printDevices(snap)

            case "on", "enable", "start":
                try router.enableBlackHole(outputQuery: rest.isEmpty ? nil : rest)
                printStatus(router.snapshot())

            case "off", "disable", "stop":
                try router.disableBlackHole(outputQuery: rest.isEmpty ? nil : rest)
                printStatus(router.snapshot())

            case "toggle", "t":
                _ = try router.toggleBlackHole()
                printStatus(router.snapshot())

            case "out", "output":
                guard !rest.isEmpty else {
                    let snap = router.snapshot()
                    printDevices(snap)
                    return
                }
                try router.selectPhysicalOutput(queryOrUID: rest)
                printStatus(router.snapshot())

            case "in", "input", "mic":
                guard !rest.isEmpty else {
                    let snap = router.snapshot()
                    printDevices(snap)
                    return
                }
                try router.selectInput(queryOrUID: rest)
                printStatus(router.snapshot())

            case "vol", "volume", "v":
                let snap = router.snapshot()
                let cur = (snap.activePhysicalOutput?.volume ?? 0.5) * 100.0
                guard !rest.isEmpty else {
                    print("Aktuální hlasitost (\(snap.activePhysicalOutput?.name ?? "?")): \(Int(round(cur))) %")
                    return
                }
                let targetPct: Float
                if rest.hasPrefix("+") || rest.hasPrefix("-"), let delta = Float(rest) {
                    targetPct = cur + delta
                } else if let absVal = Float(rest.replacingOccurrences(of: "%", with: "")) {
                    targetPct = absVal
                } else {
                    print("Zadej číslo 0–100 nebo posun např. +10 / -10.")
                    exit(1)
                }
                try router.setPhysicalOutputVolume(targetPct / 100.0)
                printStatus(router.snapshot())

            case "app", "gui", "menubar":
                launchMenuBarApp()

            case "help", "-h", "--help":
                printHelp()

            default:
                print("Neznámý příkaz '\(cmd)'.")
                printHelp()
                exit(1)
            }
        } catch {
            fputs("Chyba: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
}
