\ chess-sound.fth - the M6 move / error / checkmate cues.
\
\ The I2S FIFO is 128 samples at 21.09375 kHz.  SFX! pushes one signed sample
\ and blocks when the FIFO is full, so TONE's sample count is also its length.
\ The tone is a square wave with a 16-bit phase accumulator; the volume is
\ deliberately low.
\
\ SOUND-ON? is false in attract mode.  The event counters still advance so the
\ simulator tests can check the triggers without a sound card.

decimal

variable sound-on?  -1 sound-on? !
variable sfx-done
variable sfx-move-count
variable sfx-error-count
variable sfx-tata-count
variable sfx-phase
variable sfx-freq
variable sfx-samples

: sfx-off ( -- ) 0 sfx-ctl! ;

: sfx-sample ( inc -- )
  sfx-phase @ + dup sfx-phase ! 0x8000 and
  if 0x1800 else 0x1800 negate then sfx! ;

: tone ( freq samples -- )
  sfx-samples ! sfx-freq !
  2 sfx-ctl!
  0 sfx-phase !
  sfx-freq @ 65536 21093 */
  sfx-samples @ 0 do dup sfx-sample loop drop
  0 sfx-ctl! ;

: sfx-move ( -- )
  1 sfx-move-count +!
  sound-on? @ if 420 528 tone then ;

\ 900 -> 400 Hz over about 70 ms.
: sfx-error ( -- )
  1 sfx-error-count +!
  sound-on? @ if
    2 sfx-ctl!
    0 sfx-phase !
    1500 0 do
      900 i 500 1500 */ -
      65536 21093 */
      sfx-sample
    loop
    0 sfx-ctl!
  then ;

\ Two notes, about 250 ms total.
: sfx-tata ( -- )
  1 sfx-tata-count +!
  sound-on? @ if
    660 2636 tone
    880 3515 tone
  then ;
