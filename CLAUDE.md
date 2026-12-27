# blackhole-switch

Nativní macOS nástroj (Menu Bar aplikace + terminálové CLI `bh`) pro okamžité zapínání a vypínání routování systémového zvuku do virtuálního kabelu **BlackHole 2ch** současně s poslechem ve sluchátkách nebo reproduktorech (přes CoreAudio Multi-Output Device).

## Struktura projektu

- `Sources/AudioCore/AudioCore.swift` – sdílené CoreAudio jádro: detekce fyzických výstupů a vstupů, automatická konfigurace `Multi-Output Device` (master zařízení + `BlackHole 2ch` s Drift Correction), hlídání 100 % (0 dB) hlasitosti a shodné vzorkovací frekvence na BlackHole, přímé ovládání hardwarové hlasitosti sluchátek/reproduktorů.
- `Sources/BHCLI/CLI.swift` – terminálový příkaz `bh` (interaktivní menu i rychlé příkazy `on`, `off`, `toggle`, `out`, `in`, `vol`, `status`).
- `Sources/BlackHoleSwitchApp/MenuBarApp.swift` – SwiftUI Menu Bar aplikace `BlackHole Switch.app` (`LSUIElement`), která sedí v horní liště Macu a živě reaguje na změny audio zařízení.
- `install.sh` – zkompiluje a nainstaluje `~/.local/bin/bh` a `~/Applications/BlackHole Switch.app`.

## Jak projekt sestavit, nainstalovat a testovat

```bash
# Sestavení a instalace do ~/.local/bin/bh a ~/Applications/BlackHole Switch.app
./install.sh

# Alternativně ověření překladu přes Swift Package Manager
swift build

# Rychlé ověření CLI
bh status
bh toggle
bh app
```
