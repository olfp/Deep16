MODULE Strings;
(* NUL-terminated strings in DS, addressed by offset.

   A pointer here is a plain INTEGER DS offset, which is what SYSTEM.ADR of a
   CHAR array yields and what BDOS expects for a file name. The compiler has
   no string type yet, so length is found by scanning for the terminator. *)

  IMPORT SYSTEM;

  PROCEDURE Length*(s: INTEGER): INTEGER;
    VAR c, n: INTEGER;
  BEGIN
    n := 0;
    SYSTEM.GET(s, c);
    WHILE c # 0 DO
      INC(n);
      SYSTEM.GET(s + n, c)
    END;
    RETURN n
  END Length;

  (* Copy src to dst, including the terminator. The caller guarantees dst is
     large enough - there is no bound in the signature yet. *)
  PROCEDURE Copy*(src, dst: INTEGER);
    VAR c, n: INTEGER;
  BEGIN
    n := 0;
    SYSTEM.GET(src, c);
    WHILE c # 0 DO
      SYSTEM.PUT(dst + n, c);
      INC(n);
      SYSTEM.GET(src + n, c)
    END;
    SYSTEM.PUT(dst + n, 0)
  END Copy;

  (* Negative, zero or positive like C's strcmp. *)
  PROCEDURE Compare*(a, b: INTEGER): INTEGER;
    VAR ca, cb, n: INTEGER;
  BEGIN
    n := 0;
    SYSTEM.GET(a, ca);
    SYSTEM.GET(b, cb);
    WHILE ca = cb DO
      IF ca = 0 THEN RETURN 0 END;
      INC(n);
      SYSTEM.GET(a + n, ca);
      SYSTEM.GET(b + n, cb)
    END;
    RETURN ca - cb
  END Compare;

  (* Append src to the end of dst, including the terminator. *)
  PROCEDURE Append*(src, dst: INTEGER);
    VAR c, i, j: INTEGER;
  BEGIN
    i := 0;
    SYSTEM.GET(dst, c);
    WHILE c # 0 DO
      INC(i);
      SYSTEM.GET(dst + i, c)
    END;
    j := 0;
    SYSTEM.GET(src, c);
    WHILE c # 0 DO
      SYSTEM.PUT(dst + i, c);
      INC(i); INC(j);
      SYSTEM.GET(src + j, c)
    END;
    SYSTEM.PUT(dst + i, 0)
  END Append;

  (* Copy at most n characters from src starting at pos into dst. *)
  PROCEDURE Extract*(src, pos, n: INTEGER; dst: INTEGER);
    VAR c, i: INTEGER;
  BEGIN
    IF pos < 0 THEN pos := 0 END;
    IF n < 0 THEN n := 0 END;
    i := 0;
    SYSTEM.GET(src + pos, c);
    WHILE c # 0 DO
      IF i < n THEN
        SYSTEM.PUT(dst + i, c);
        INC(i);
        SYSTEM.GET(src + pos + i, c)
      ELSE
        c := 0
      END
    END;
    SYSTEM.PUT(dst + i, 0)
  END Extract;

  (* Insert src before dst[pos], shifting the rest right. *)
  PROCEDURE Insert*(src, pos: INTEGER; dst: INTEGER);
    VAR lenS, lenD, i, c: INTEGER;
  BEGIN
    lenS := Length(src);
    lenD := Length(dst);
    IF pos < 0 THEN pos := 0 END;
    IF pos > lenD THEN pos := lenD END;
    i := lenD;
    WHILE i >= pos DO
      SYSTEM.GET(dst + i, c);
      SYSTEM.PUT(dst + i + lenS, c);
      DEC(i)
    END;
    i := 0;
    WHILE i < lenS DO
      SYSTEM.GET(src + i, c);
      SYSTEM.PUT(dst + pos + i, c);
      INC(i)
    END
  END Insert;

  (* Delete n characters from s at pos, shifting the tail left. *)
  PROCEDURE Delete*(s, pos, n: INTEGER);
    VAR len, i, c: INTEGER;
  BEGIN
    len := Length(s);
    IF pos < 0 THEN pos := 0 END;
    IF n < 0 THEN n := 0 END;
    IF pos <= len THEN
      IF pos + n > len THEN n := len - pos END;
      i := pos;
      WHILE i + n <= len DO
        SYSTEM.GET(s + i + n, c);
        SYSTEM.PUT(s + i, c);
        IF c = 0 THEN RETURN END;
        INC(i)
      END
    END
  END Delete;

  PROCEDURE MatchAt(pattern, s, off: INTEGER): BOOLEAN;
    VAR i, cp, cs: INTEGER;
  BEGIN
    i := 0;
    SYSTEM.GET(pattern + i, cp);
    WHILE cp # 0 DO
      SYSTEM.GET(s + off + i, cs);
      IF cs # cp THEN RETURN FALSE END;
      INC(i);
      SYSTEM.GET(pattern + i, cp)
    END;
    RETURN TRUE
  END MatchAt;

  (* First position of pattern in s, or -1 when absent. *)
  PROCEDURE Pos*(pattern, s: INTEGER): INTEGER;
    VAR pl, sl, i: INTEGER;
  BEGIN
    pl := Length(pattern);
    sl := Length(s);
    IF pl = 0 THEN RETURN 0 END;
    IF pl > sl THEN RETURN -1 END;
    i := 0;
    WHILE i <= sl - pl DO
      IF MatchAt(pattern, s, i) THEN RETURN i END;
      INC(i)
    END;
    RETURN -1
  END Pos;

  (* Uppercase ASCII letters in place. *)
  PROCEDURE Cap*(s: INTEGER);
    VAR c, i: INTEGER;
  BEGIN
    i := 0;
    SYSTEM.GET(s + i, c);
    WHILE c # 0 DO
      IF c >= 97 THEN
        IF c <= 122 THEN SYSTEM.PUT(s + i, c - 32) END
      END;
      INC(i);
      SYSTEM.GET(s + i, c)
    END
  END Cap;

END Strings.
