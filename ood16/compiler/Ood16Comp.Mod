MODULE Ood16Comp;
(* M4 bootstrap compiler entry.  This first stage loads IF:HELLO.MOD and
   prints the scanner's token stream: kind line:col lexeme, then EOF. *)

  IMPORT Source, Scanner, Tokens, Out;

  VAR i, n: INTEGER; t: Tokens.Token;
BEGIN
  n := Source.Load("HELLO.MOD");
  IF n < 0 THEN
    Out.String("scan: load failed "); Out.Int(n, 0); Out.Ln
  ELSE
    Scanner.Init;
    REPEAT
      Scanner.Next(t);
      Out.Int(t.kind, 0);
      Out.Char(" ");
      Out.Int(t.line, 0);
      Out.Char(":");
      Out.Int(t.col, 0);
      IF t.kind # Tokens.Eof THEN
        Out.Char(" ");
        i := 0;
        WHILE i < t.len DO
          Out.Char(Source.CharAt(t.start + i));
          i := i + 1
        END
      END;
      Out.Ln
    UNTIL t.kind = Tokens.Eof
  END
END Ood16Comp.
