\ screens/flash/lilasd.fth - LILA `!save sd:name`, loaded on demand.
\
\ LILA routes !save through the `save-cmd` vector so this module can add the
\ SD branch without growing the compiler. Load it after LILA and the device
\ tools (dev installs the `sds` writer, sd-card fills it):
\     s" lila" need   s" dev" need   s" sd-card" need   s" lilasd" need

: l-cmd-save-sd ( -- )
  l-an @ 3 > if
    l-aa @ c@ 0x20 or 0x73 =
    l-aa @ 1+ c@ 0x20 or 0x64 = and
    l-aa @ 2 + c@ 0x3a = and
    if
      l-save-text
      slice-buf 8 cells + l-psoff @
      l-aa @ 3 + l-an @ 3 -
      sds @ execute
      exit
    then
  then
  l-cmd-save ;

' l-cmd-save-sd save-cmd !
