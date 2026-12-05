Diese Hardware-Restriktion ist ein entscheidender architektonischer Punkt: Da SWI auf dem Deep16-Kern mit gesetztem Supervisor-Bit und deaktivierten Interrupts (I=0) läuft, würde jede blockierende Schleife im BIOS (wie Warten auf SPI-Flash, UART oder PS/2-Polling) Timer-, Raster- und Audio-IRQs einfrieren – was auf dem FPGA-Board zu Audio-Aussetzern oder verpassten Raster-Splits führt.
Aus dieser Restriktion ergibt sich eine saubere, strikte Rollentrennung zwischen BIOS und BDOS:
• BIOS (HAL, SWI mit I=0): Ausschließlich atomare, nicht-blockierende Primitiven (Register lesen/schreiben, ein Byte abholen/senden, Status prüfen, einen Transfer anstoßen). Alle Warteschleifen und Pollings verschwinden aus dem BIOS.
• BDOS (Systemschicht, läuft im normalen User-Kontext mit I=1): Übernimmt sämtliche Polling-Schleifen, Timeouts und Block-Transfers auf Basis der non-blocking BIOS-Calls. Da das BDOS per Far-Call (JML) im normalen Kontext (I=1) läuft, bleiben Hardware-Interrupts während Flash-Ladevorgängen oder seriellen Transfers voll aktiv.
Hier ist der angepasste Refactoring-Plan unter dieser Non-Blocking-Restriktion:

Ziel-Architektur (Non-Blocking BIOS + Interrupt-fähiges BDOS)


Schicht	Kontext & Interrupts	Verantwortung	Darf aufrufen
3. Forth-Kernel	Normal (I=1)	REPL, Compiler, Dictionary, High-Level-Wörter	BDOS (für blockierende/mehrstufige I/O- & Datei-Operationen) & BIOS (für atomare Status-/Einzelbyte-Calls)
2. BDOS	Normal (I=1, per JML)	Dateisystem (Slices, Lookup, Loader) sowie alle Polling-/Warteschleifen (Flash-Burst, Block-Read, Line-Input, PS/2-Init)	BIOS (nur non-blocking SWI-Primitiven)
1. BIOS / HAL	Supervisor (I=0, per SWI)	Ausschließlich nicht-blockierende Hardware-Zugriffe, Trap-Emulation (ILL) & ISRs (IRQ)	Nur eigene non-blocking Subroutinen & MMIO-Register


Schritt 1: Bestehende blockierende Schleifen aus dem BIOS entfernen

Zuerst müssen nicht nur die Forth-Abhängigkeiten, sondern auch alle vorhandenen Warteschleifen im BIOS eliminiert werden, die heute I=0 blockieren:
• 1.1 bios_f4 (getch) non-blocking machen: **erledigt 2026-11-18.**
	• Früher pollten uart_getch_wait / bios_getch_wait endlos auf CONSOLE_STATUS (I=0).
	• Jetzt prüft SWI 4 (getch_nb) CONSOLE_STATUS einmalig. Liegt kein Zeichen an, kehrt es sofort mit R0 = 0xFFFF zurück; sonst liefert es das Zeichen in R0. Die Warteschleife liegt in word_key und läuft mit I=1. Umgesetzt in `forth_nano.asm` und `forth.asm`; Tests decken den Idle-Fall und den normalen `key`-Pfad ab.
• 1.2 uart_mirror non-blocking machen oder per TX-FIFO/Polling im BDOS lösen: **1.2a, 1.2b (D16D) und der D16MINI-UART-Build erledigt 2026-11-18.**
	• Aktuell wartet uart_mirror_wait aktiv, bis TX-Ready (Bit 1 von 0xF0040) frei ist.
	• Neu: SWI 2 (putch_nb) schreibt nur, wenn TX-Ready gesetzt ist, und gibt Status 1 = gesendet / 0 = busy zurück. Das Polling bei vollem TX-FIFO übernimmt der Aufrufer (BDOS/Forth mit I=1).
	• 1.2a: Das BIOS bietet jetzt `uart-ready` (D16D: SWI 13, UART: SWI 6) und `put_char` pollt es mit I=1, bevor es f2 aufruft.
	• 1.2b: Auf D16D spiegeln `bios_f1` (binit), `bios_f3` (putstr) und das `getstr`-Echo nicht mehr in die UART; `put_char` übernimmt den Mirror nach dem Ready-Poll.
	• 1.2c (D16MINI-UART): `bios_f5` ist jetzt eine non-blocking RX-Pumpe (Teilzeile in `gs_active`/`gs_ptr`, Rückgabe 0/1). `read_uart_line` pollt sie mit I=1, `echo_line` sendet den Puffer-Delta über `put_char` (inkl. `BS SP BS`). `bios_f1`/`bios_f3` sind Dispatch-Stubs; `console_clear` und `bios_putstr_direct` drucken über `print_text`. Tests: `tests/uart-kernel.test.js` (Banner, Echo, Backspace, Definition, `accept`, `refill`).
• 1.3 ps2_init / ps2_send (SWI 7/8) aus dem BIOS ins BDOS verlagern: **erledigt 2026-11-18.**
	• ps2_init wartet aktuell bis zu mehrere Sekunden (ps2_wait_ticks, ps2_wait_frame) bei deaktivierten Interrupts.
	• Umgesetzt: `bios_f7` bleibt der bitweise Sender (ein Frame ist durch den Tastaturtakt begrenzt); `bios_f8` ist jetzt ein non-blocking Status/Timer-Snapshot. Die Reset-/ACK-/BAT-/Enable-Statemachine läuft als BDOS-Funktion 9 in `bdos_ps2_init` (0x1F78) mit I=1. `binit` ruft sie nicht mehr auf; der Kernel ruft BDOS 9 nach `binit` und vor Menü/Banner. Tests: `tests/ps2-bios.test.js`, `tests/segmented.test.js`.
• 1.4 ILL-Handler und BIOS-Variablen isolieren (wie zuvor geplant): **erledigt 2026-11-18.**
	• udiv16, sdiv32, udiv und div16_call sind als BIOS-Kopien vorhanden (0x5550 bzw. 0x578F); der ILL-Handler läuft über einen Trampolin (0x4D24) in der BIOS-Kopie (CS=0x3000, Offset 0x600) und ruft diese Kopien. Die Forth-Aufrufstellen sind auf die BIOS-SWIs 14/15 umgestellt (Rückfall auf die Kernel-Kopien nur für Nicht-D16D-Builds); f16 war der ungenutzte udiv-Stub und ist seit 2026-11-19 `constat`. **Nachtrag 2026-12-05:** Die SWIs 14/15 sind wieder retired; die Forth-Aufrufstellen nutzen die Kernel-Kopien, der ILL-Trap ruft weiterhin die BIOS-Kopien.
	• Alle BIOS-Zustandsvariablen (gs_active, gs_ptr, tile_row, tile_col, out_col, text_attr usw.) wandern in ein eigenes BIOS-Datensegment (0x5700+), und das BIOS sichert R4–R12 selbstständig.
	• Befund 2026-11-18: Der ILL-Umzug, die Divisions-SWIs 14–15 und der Zustandsumzug sind umgesetzt. Die Zellen liegen im gemeinsamen BIOS-Block 0x5790 (gültig ab 0x4A00 und 0x5600); der Kernel liest/schreibt `out_col`, `tile_off` und `gs_active` über die Accessoren f17–f19. Beim ersten Anlauf schrieb der ANSI-Parser `out_esc` noch über DS, während er es über CS las, sodass ESC-Sequenzen als Glyphen im Tilemap landeten; die Stores sind jetzt CS. BIOS-Funktionszahl: 23 (f16 dient seit 2026-11-19 als `constat`).

Schritt 2: Atomare, nicht-blockierende SPI- & UART-Primitiven im BIOS

**Stand 2026-11-19: abgeschlossen.** f16 `constat`, f20 `spi_ctrl`, f21 `spi_start` und f22 `spi_poll` sind umgesetzt (Tests: `tests/spi-bios.test.js`, `tests/segmented.test.js`). `getch_nb` (f4) und `constat` (f16) decken UART/PS-2-Status ab. Echo und Tile-Blitting brauchen keine neuen BIOS-Funktionen: `echo`/`echo?` und `tile-row` existieren bereits als Kernel-Wörter; `tile-row` schreibt die 80 Zellen direkt.

Schritt 3: BDOS als Interrupt-freundliche (I=1) Polling- & Treiberschicht

**Stand 2026-11-19: abgeschlossen.** `spi_put`/`spi_get` pollen die SPI-Register direkt aus dem BDOS. Das ist für den Menu-Pfad nötig, denn das Menu läuft im BIOS-Shadow-Bank; ein verschachtelter SWI könnte die Funktionsnummer nicht über die normale Bank übergeben. Im normalen Kontext bleibt I=1, sodass Timer/Raster/Audio weiterlaufen. `dir_read`, `bdos_lookup`, `bdos_load` und `bdos_read_slice` nutzen diesen Pfad; **3.3 (serial-read)** ist BDOS-Funktion 10, **3.4 (PS/2-Init)** BDOS-Funktion 9. Die essenziellen SPI-Wörter sind ebenfalls umgestellt: **Funktion 12** (`spi-ctrl!`, CS/SPDIV über BIOS f20) und **Funktion 13** (`spi-xfer`, ein Byte über f21/f22). **Funktion 14–23** bedienen Palette, I2S, SIC und das Sound-Fenster für `graphics`/`audio`, **Funktion 24–26** (`gfx@`/`gfx!`/`gfx-cp`) die übrigen Grafik-Register.

Das BDOS läuft per Far-Call (JML) im normalen Kontext (I=1). Hier finden ab sofort alle Schleifen statt, die auf Hardware warten müssen:
• 3.1 BDOS-SPI-Transfer:
	• Setzt CS/SPDIV einmal und pollt dann SPI_STAT direkt; die Schleife läuft im BDOS (normal I=1, Menu I=0).
	• Funktion 12 (`bdos_spi_ctrl`) und Funktion 13 (`bdos_spi_xfer`) geben den geladenen Forth-Modulen eine SPI-API ohne MMIO; `essentials` und `sd` benutzen sie.
	• Funktion 14–23 (`bdos_palette`, `bdos_i2s_*`, `bdos_sic_*`, `bdos_sample_*`) nehmen Palette, I2S, SIC und das Sound-Fenster aus `graphics`/`audio`; die Module rufen nur noch `pal-bank!`, `sfx!`/`sfx-ctl!`, `sic-enable!` und `snd!`/`snd@`/`snd-cpy`.
	• Funktion 24–26 (`bdos_gfx_read`/`_write`/`_copy`) geben `graphics` `gfx@`, `gfx!` und `gfx-cp` für SIC-Status, Raster, Row-Scroll, Scene/OAM, Split-Register und die Sprite-Kopie. BIOS f23 (`0x57E4`) schreibt `0xB0`/`0xB2` in einem SWI atomar, damit `sic-enable!`/`sic-pending!` keine IRQ zwischen Wert und Enable zulassen.
• 3.2 BDOS-Slice-Reader (bdos_read_slice, Funktion 11):
	• bdos_dir (1), bdos_lookup (2), bdos_load (3) und bdos_read_slice (11) nutzen denselben SPI-Pfad.
	• bdos_read_slice kopiert eine 4-KiB-Quellenscheibe in den Puffer des Aufrufers und stellt DS/ES wieder her; `bdos-slice` ist der Forth-Einstieg.
• 3.3 BDOS-Block-UART-Reader (bdos_serial_read, Funktion 10): XMODEM-Paare, Abbruch bei PS/2-Taste.
• 3.4 BDOS-PS/2-Init (bdos_ps2_init, Funktion 9): Reset-/ACK-/BAT-/Enable-Handshake ohne I=0-Wartezeiten.
• 3.5 BDOS-Slice-Schreiber (bdos_fwrite, Funktion 7): **Umgesetzt 2026-11-20.** R1 = Slice, R4 = Quelloffset im DS des Aufrufers, `bd_count` = Zellen. Der Schreiber löscht den 4-KiB-Sektor und programmiert ihn seitenweise (WREN, 0x20-Erase, 0x02-Page-Programm, WIP-Poll); die vier Treiberroutinen (`fd_wren`, `fd_wait`, `fd_cmd`, `fd_program`) liegen in den freien BDOS-Lücken. Das Quell-Header-Bit 15 schützt vor Schreiben; `slice-force` löscht es im Speicherabbild. `slice-write ( src slice u -- r )` ist der Forth-Einstieg (Boot-Skript, Primitiv bei `0x4988`), und `slice-flush` in `essentials` speichert nur noch darüber. Lesen bleibt Funktion 11 (`bdos-slice`).
• 3.6 BDOS-Slice-Dateiverwaltung (Funktionen 27–29): **Umgesetzt 2026-11-20.** `fcreate` (R1 = Name, R4 = Typ) vergibt eine Scheibe von oben (`bd_next`), schreibt Kopf und Verzeichniseintrag und liefert die Scheibennummer; `fdelete` (R1 = Name) löscht den Eintrag; `fsize` (R1 = Scheibe) liefert Textlänge ohne LF-Füllung, die Wortzahl eines Binärkopfs oder 2040. Der Code liegt im statischen Gap `0x3FCD`–`0x417C`, den die D16NANO-Builds nicht als Dictionary nutzen (es liegt in PSRAM); die einfachen `CONSOLE_UART`-Builds assemblieren ihn nicht.


Schritt 4: Forth-Kernel auf BDOS & Non-Blocking BIOS umstellen

• key (word_key): Ruft SWI 4 (getch_nb) in einer kleinen Forth-Schleife auf, bis ein Zeichen kommt (läuft mit I=1). **Umgesetzt.**
• key? (word_keyq): Ruft SWI 16 (constat) auf. **Umgesetzt 2026-11-19**; dabei wurde der Gfx-Rückweg korrigiert: `gfx_back`/`gfx_none` holen TIB jetzt CS-relativ aus `bios_gfx_r6` statt über DS.
• emit / put_char: Ruft SWI 2 (putch_nb) auf (bei busy wird kurz wiederholt, weiterhin mit I=1). **Umgesetzt: `emit` geht über `put_char`.**
• serial-read: Delegiert direkt an BDOS Funktion 10 (bdos_serial_read). **Umgesetzt.**
• boot_script: **Umgesetzt 2026-11-19.** Der kanonische `forth/boot.fth` liest Quellenscheiben über `bdos-slice` (BDOS-Funktion 11). `cf-burst` bleibt als Roh-Streamer für Editor/Tests verfügbar, ist aber nicht mehr der Boot-Pfad. Die Board-U-Flut lag an `put_char`, das im Build ohne `CONSOLE_MIRROR` R2/R3 verlor; `put_char` bewahrt jetzt R1–R3, und der D16SEG-Test ohne `CONSOLE_MIRROR` deckt den Pfad ab.

Übersicht der neuen Aufruf- und Interrupt-Garantien

1. Keine I=0-Warteschleifen mehr: Jede SWI-Routine hat eine feste, kurze Obergrenze an Taktzyklen (kein Warten auf langsame Peripherie).
2. Kein Hardware-Durchgriff aus Kernel/BDOS: Der Kernel und BDOS sprechen Hardware nur über BIOS/BDOS an. `essentials`/`sd` (SPI, BDOS 12/13) und `graphics`/`audio` (Palette, I2S, Sound-Fenster, BDOS 14–23 sowie Grafik-Register, BDOS 24–26) enthalten keine entsprechenden Registeradressen mehr. Einzige Ausnahme bleiben die fünf SIC-Schreibwörter `irq-on`/`irq-off`/`irq-clear` und `raster-on`/`raster-off` in `graphics`: der Raster-/Timer-Test pinnt ihr Zyklusverhalten, deshalb schreiben sie `0xB0`/`0xB2` weiterhin direkt.
3. Strikte Einbahnstraße:
	• Forth ruft BDOS (für Files, Burst-I/O, PS/2-Init) und BIOS (für schnelle non-blocking Status-/I/O-Calls).
	• BDOS ruft ausschließlich BIOS (SWI).
	• BIOS ruft niemanden oberhalb auf und kennt keine Forth-Variablen.
Schritt 1.1, 1.2a/b/c, 1.3, 1.4, 2, 3 und 4 sind umgesetzt (2026-11-19). Der D16MINI-Build ist seit 2026-11-19 archiviert. `serial-read`, `key?`, `emit` und der Bootloader nutzen BDOS/BIOS wie geplant; der Gfx-Rückweg und `put_char` (R1–R3) sind repariert. Die SPI-/Config-Flash-Helfer in `essentials` (und damit auch `sd`) sind hinter BDOS 12/13 gezogen, die Palette-/I2S-/Sound-Helfer in `graphics`/`audio` hinter BDOS 14–23 und die Grafik-Register hinter BDOS 24–26 (plus BIOS f23 für den atomaren SIC-Schreibvorgang). Damit ist Schritt 1 abgeschlossen; direkt bleibt nur das bewusst unveränderte SIC-Schreibpaar für den Raster-Test. Seit 2026-11-20 schreibt BDOS Funktion 7 ganze Slices zurück, sodass der Editor über den System-Layer speichert.
