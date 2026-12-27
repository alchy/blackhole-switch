# BlackHole Switch (`bh`)

Jednoduché přepínání audio výstupu na Macu mezi **běžným poslechem** (sluchátka / reproduktory) a **současným posíláním zvuku do BlackHole 2ch** (pro nahrávání v Audacity, OBS apod.) – včetně výběru výstupu, vstupu a ovládání hlasitosti sluchátek i při aktivním Multi-Output Device.

## Instalace / Rebuild

```bash
./install.sh
```

Nainstaluje:
- Menu Bar aplikaci: `~/Applications/BlackHole Switch.app`
- CLI nástroj: `~/.local/bin/bh`

## Použití z terminálu (`bh`)

```bash
bh                  # Interaktivní menu
bh status           # Přehled aktuálního stavu a zařízení
bh on               # Zapne BlackHole + aktuální sluchátka/reproduktory
bh on BSX           # Zapne BlackHole + konkrétní výstup (podle části názvu)
bh off              # Vypne BlackHole (vrátí přímý výstup + klávesy hlasitosti)
bh toggle           # Přepne zapnuto / vypnuto
bh out Speakers     # Přepne poslechové zařízení (funguje se zapnutým i vypnutým BlackHole)
bh in MacBook       # Přepne systémový mikrofon
bh vol 60           # Nastaví hlasitost poslechu na 60 % (funguje i při Multi-Output!)
bh vol +10          # Zvýší hlasitost poslechu o 10 %
bh app              # Spustí ikonu v horní liště Macu
```
