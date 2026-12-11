\ screens/flash/audio.fth - one μ-law sample voice.
\ Loaded on demand with: s" audio" need
\ A sample is one or more linked type-0x0A slices: 2040 cells of packed
\ μ-law bytes each. `sample` is the blocking demo; `sample-start` /
\ `sample-stop` play in the background from the sound window, paced by the
\ I2S FIFO-low IRQ.
\ The I2S and SIC words are kernel words over BIOS f14/f15.
: sfx-off ( -- )      0 sfx-ctl! ;
create ulaw-table
  0x8284, 0x8684, 0x8A84, 0x8E84, 0x9284, 0x9684, 0x9A84, 0x9E84,
  0xA284, 0xA684, 0xAA84, 0xAE84, 0xB284, 0xB684, 0xBA84, 0xBE84,
  0xC184, 0xC384, 0xC584, 0xC784, 0xC984, 0xCB84, 0xCD84, 0xCF84,
  0xD184, 0xD384, 0xD584, 0xD784, 0xD984, 0xDB84, 0xDD84, 0xDF84,
  0xE104, 0xE204, 0xE304, 0xE404, 0xE504, 0xE604, 0xE704, 0xE804,
  0xE904, 0xEA04, 0xEB04, 0xEC04, 0xED04, 0xEE04, 0xEF04, 0xF004,
  0xF0C4, 0xF144, 0xF1C4, 0xF244, 0xF2C4, 0xF344, 0xF3C4, 0xF444,
  0xF4C4, 0xF544, 0xF5C4, 0xF644, 0xF6C4, 0xF744, 0xF7C4, 0xF844,
  0xF8A4, 0xF8E4, 0xF924, 0xF964, 0xF9A4, 0xF9E4, 0xFA24, 0xFA64,
  0xFAA4, 0xFAE4, 0xFB24, 0xFB64, 0xFBA4, 0xFBE4, 0xFC24, 0xFC64,
  0xFC94, 0xFCB4, 0xFCD4, 0xFCF4, 0xFD14, 0xFD34, 0xFD54, 0xFD74,
  0xFD94, 0xFDB4, 0xFDD4, 0xFDF4, 0xFE14, 0xFE34, 0xFE54, 0xFE74,
  0xFE8C, 0xFE9C, 0xFEAC, 0xFEBC, 0xFECC, 0xFEDC, 0xFEEC, 0xFEFC,
  0xFF0C, 0xFF1C, 0xFF2C, 0xFF3C, 0xFF4C, 0xFF5C, 0xFF6C, 0xFF7C,
  0xFF88, 0xFF90, 0xFF98, 0xFFA0, 0xFFA8, 0xFFB0, 0xFFB8, 0xFFC0,
  0xFFC8, 0xFFD0, 0xFFD8, 0xFFE0, 0xFFE8, 0xFFF0, 0xFFF8, 0x0000,

\ The IRQ player streams from segment 0xE000:
\   0x00 run, 0x01 loop, 0x02 pos, 0x03 end, 0x04 burst count
\   0x08..0x87 the 128-cell magnitude table
\   0x100.. one slice of packed μ-law bytes (two samples per cell)
0x00 constant sw-run
0x01 constant sw-loop
0x02 constant sw-pos
0x03 constant sw-end
0x04 constant sw-count
0x08 constant sw-table
0x100 constant sw-data

: sample-run? ( -- f ) sw-run snd@ ;
: sample-irq-on ( -- )  sic-enable@ 4 or sic-enable! ;
: sample-irq-off ( -- ) sic-enable@ 0xFFFB and sic-enable! ;

: sample-table! ( -- )
  ulaw-table sw-table 128 snd-cpy ;
variable sample-cells drop
variable sample-a drop
variable sample-first drop
: sample-one ( n -- next )
  dup slice sample-a !
  sample-a @ slice-valid? 0= if drop 0xFFFF exit then
  sample-a @ slice-link >r
  drop
  sample-a @ 8 cells +  sw-data sample-cells @ +  2040 snd-cpy
  2040 sample-cells +!
  r> ;
: sample-chain ( n -- cells )
  0 sample-cells !
  begin dup 0xFFFF <> while sample-one repeat drop
  sample-cells @ ;

: sample-stop ( -- )
  0 sw-run snd!
  2 sfx-ctl!
  sample-irq-off
  4 sic-pending! ;
: sample-slice ( n -- )
  sample-stop
  dup sample-first !
  dup 0 512 within 0= if ." sample: 0..511" cr drop exit then
  slice dup slice-valid? 0= if
    drop ." sample: no slice" cr exit
  then
  dup slice-type 0x0A <> if
    drop ." sample: not ulaw" cr exit
  then drop
  sample-table!
  sample-first @ sample-chain
  0 sw-pos snd!
  2* sw-end snd!
  0 sw-loop snd!
  0 sw-count snd!
  2 sfx-ctl!
  1 sw-run snd!
  9 sfx-ctl!
  sample-irq-on ;
: sample-play ( n -- )
  sample-slice
  begin sample-run? while repeat
  2 sfx-ctl! ;
: sample ( n -- ) sample-play ;

\ ---- ULAW files on the FAT card ----------------------------------------
\ A μ-law file is raw bytes; the player wants two samples per cell, so the
\ stream is packed on the way into the 0xE000 sound window. The caller
\ selects the volume with `use-if`/`use-sd`. `sample-start` keeps the slice
\ form for the BF sample slices; `sample-file` is the FAT form.
variable sample-cells-now drop
: sample-pack ( n -- )
  2/ 0 ?do
    slice-buf 8 cells + i 2* + c@
    slice-buf 8 cells + i 2* 1+ + c@ 8 lshift or
    sample-cells-now @ es!
    1 sample-cells-now +!
  loop ;
: sample-file ( a u -- )
  sample-stop
  sd-need 0= if 2drop exit then
  2dup find-out sfind
  0<> if ." sample: not found: " 2dup type cr 2drop exit then
  0 sopen dup 0< if drop ." sample: open failed" cr exit then
  >r
  sw-data sample-cells-now !
  0xE000 seg-base!
  begin
    r@ slice-buf 8 cells + 2040 sread
    dup 0>
  while
    dup 1 and if
      1- dup sample-pack
      slice-buf 8 cells + over + c@ 0xFF 8 lshift or
      sample-cells-now @ es!
      1 sample-cells-now +!
      drop
    else
      sample-pack
    then
  repeat drop
  r> sclose drop
  0xF000 seg-base!
  sample-cells-now @ sw-data - 0= if ." sample: empty" cr exit then
  sample-table!
  0 sw-pos snd!
  sample-cells-now @ sw-data - 2* sw-end snd!
  0 sw-loop snd!
  0 sw-count snd!
  2 sfx-ctl!
  1 sw-run snd!
  9 sfx-ctl!
  sample-irq-on ;

: sample-start ( n -- ) sample-slice ;

\ Foreground μ-law decode, used by `see`/tests and by callers that want to
\ produce one PCM word without the IRQ player.
: sample-byte ( i -- b )
  dup 1 rshift slice-buf 8 cells + + @
  swap 1 and if 8 rshift then 0xff and ;
: sample-value ( i -- n )
  sample-byte dup 0x80 and if
    0x7f and ulaw-table + @ negate
  else
    0x7f and ulaw-table + @
  then ;
