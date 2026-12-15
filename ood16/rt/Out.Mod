MODULE Out;
(* Console output over the BIOS chapter.

   Strings are NUL-terminated DS cell arrays, either a string literal (which
   OPV16 copies into module data) or a CHAR array. Open arrays are currently
   passed as one address cell; a library procedure takes them as NUL-terminated.
   Int prints right-justified in a field of width n (0 means no padding). *)

  IMPORT Bios;

  PROCEDURE Char*(ch: CHAR);
  BEGIN
    Bios.PutChar(ch)
  END Char;

  PROCEDURE Ln*;
  BEGIN
    Bios.PutChar(CHR(10))
  END Ln;

  PROCEDURE String*(s: ARRAY OF CHAR);
    VAR i: INTEGER;
  BEGIN
    i := 0;
    WHILE s[i] # 0X DO
      Bios.PutChar(s[i]);
      INC(i)
    END
  END String;

  PROCEDURE PutDigits(x: INTEGER);
  BEGIN
    IF x >= 10 THEN PutDigits(x DIV 10) END;
    Bios.PutChar(CHR(48 + x MOD 10))
  END PutDigits;

  PROCEDURE Digits(x: INTEGER): INTEGER;
  BEGIN
    IF x >= 10 THEN RETURN Digits(x DIV 10) + 1 END;
    RETURN 1
  END Digits;

  PROCEDURE Int*(x, n: INTEGER);
    VAR neg, d, k: INTEGER;
  BEGIN
    (* -32768 has no positive magnitude in a 16-bit INTEGER *)
    IF x < -32767 THEN
      k := n - 6;
      WHILE k > 0 DO
        Bios.PutChar(CHR(32));
        DEC(k)
      END;
      String("-32768")
    ELSE
      neg := 0;
      IF x < 0 THEN
        neg := 1;
        x := -x
      END;
      d := Digits(x) + neg;
      k := n - d;
      WHILE k > 0 DO
        Bios.PutChar(CHR(32));
        DEC(k)
      END;
      IF neg # 0 THEN Bios.PutChar(CHR(45)) END;
      PutDigits(x)
    END
  END Int;

END Out.
