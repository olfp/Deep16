MODULE Ood16Comp;
(* M4 bootstrap compiler entry.  Loads IF:HELLO.MOD, parses it, fills the
   symbol table, prints the module/import/type/var/procedure symbols and
   emits assembly when the module body and procedures are supported. *)

  IMPORT Source, Symbols, Parser, Emitter, Linker, Out;

  VAR i, j, n, ns, nl, start, len, rc: INTEGER;
BEGIN
  n := Source.Load("HELLO.MOD");
  IF n < 0 THEN
    Out.String("scan: load failed "); Out.Int(n, 0); Out.Ln
  ELSE
    Parser.ParseProgram;
    IF Parser.Errors() > 0 THEN
      Out.String("parse: error ");
      Out.Int(Parser.ErrorCode(), 0);
      Out.Char(" ");
      Out.Int(Parser.ErrorLine(), 0);
      Out.Char(":");
      Out.Int(Parser.ErrorCol(), 0);
      Out.Ln
    ELSE
      ns := Symbols.Count();
      Out.String("parse: ok ");
      Out.Int(ns, 0);
      Out.Ln;
      i := 0;
      WHILE i < ns DO
        Out.String("sym ");
        Out.Int(Symbols.Kind(i), 0);
        Out.Char(" ");
        Out.Int(Symbols.ScopeOf(i), 0);
        Out.Char(" ");
        Out.Int(Symbols.Line(i), 0);
        Out.Char(":");
        Out.Int(Symbols.Col(i), 0);
        Out.Char(" ");
        start := Symbols.Start(i);
        len := Symbols.Len(i);
        j := 0;
        WHILE j < len DO
          Out.Char(Source.CharAt(start + j));
          j := j + 1
        END;
        Out.Ln;
        i := i + 1
      END;
      IF Parser.Body() # 0 THEN
        Linker.Reset;
        rc := Emitter.Emit(Parser.Body());
        IF rc = 0 THEN
          rc := Linker.WriteExe();
          IF rc = 0 THEN
            Out.String("link: exe ok"); Out.Ln
          ELSE
            Out.String("link: exe error ");
            Out.Int(rc, 0);
            Out.Ln
          END
        END
      END
    END
  END
END Ood16Comp.
