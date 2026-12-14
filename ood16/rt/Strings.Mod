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

END Strings.
