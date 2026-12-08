\ screens/flash/sd-base.fth - the FAT file core, loaded into the base dict.
\
\ Lila and the on-demand expansion share this surface: mount, open, close,
\ read, write, delete and the directory walk. It uses only DS request and
\ record cells, never the raw-sector buffer, so it can stay small enough for
\ the base dictionary.
\
\ Load it after the BDOS chapter is installed:
\     s" sd-base" need   (then optionally s" sd-expansion" need)
\
\ The one-handle boundary is the BDOS's: fat_open keeps a single f_h_valid
\ record, so file operations are serialized. A future multi-handle API needs
\ a BDOS table, not a wider Forth surface.

create zbuf 32 cells allot
variable sd-inited drop
variable fat-mounted drop
create fat-req 3 cells allot
create find-req 2 cells allot
create find-out 16 cells allot

\ ( addr len -- addrZ ) copies at most 31 characters and appends a NUL.
: >z ( addr len -- addrZ )
  dup 31 > if drop 31 then
  dup >r
  zbuf swap move
  r@ zbuf + 0 swap c!
  r> drop
  zbuf ;

\ ---- mount --------------------------------------------------------------
: sd-init ( -- status )
  0 0 30 bdos
  dup 0= sd-inited !
  dup 0= if 0 fat-mounted ! then ;
: fat-mount ( -- status )
  0 0 33 bdos
  dup 0= if 1 sd-inited ! 1 fat-mounted ! else 0 fat-mounted ! then ;
\ Bring the FAT volume up if needed; 0 = ready.
: sd-ensure ( -- status )
  fat-mounted @ if 0 exit then
  sd-inited @ 0= if sd-init ?dup if exit then then
  fat-mount ;

\ ---- files --------------------------------------------------------------
: sopen ( addr len mode -- handle )
  sd-ensure ?dup if 2drop 2drop -1 exit then
  >r >z r> 34 bdos ;
: sclose ( handle -- status )
  sd-ensure ?dup if drop drop -1 exit then
  0 37 bdos ;
: sdel ( addr len -- status )
  sd-ensure ?dup if 2drop drop -1 exit then
  >z 0 38 bdos ;

: sread ( handle dst len -- n )
  sd-ensure ?dup if 2drop 2drop -1 exit then
  fat-req 2 cells + !
  fat-req 1 cells + !
  fat-req !
  fat-req 0 35 bdos ;

: swrite ( handle src len -- n )
  sd-ensure ?dup if 2drop 2drop -1 exit then
  fat-req 2 cells + !
  fat-req 1 cells + !
  fat-req !
  fat-req 0 36 bdos ;

\ ---- directory walk -----------------------------------------------------
: sfind ( addr len out -- r0 )
  >r >z
  sd-ensure ?dup if r> drop 2drop -1 exit then
  r> find-req 1 cells + !
  find-req !
  find-req 0 39 bdos ;

: snext ( out -- r0 )
  sd-ensure ?dup if drop drop -1 exit then
  find-req 1 cells + !
  0 find-req !
  find-req 0 39 bdos ;

\ The save vector and the Forth `save` helper deliberately live in the
\ expansion, so this core stays below the 2-slice base-dict headroom. Lila
\ will call sopen/swrite/sclose directly; the Forth tool layer keeps sds.
