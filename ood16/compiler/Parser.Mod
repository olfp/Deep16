MODULE Parser;
(* M4 recursive-descent parser for the Oberon-2 surface used by ood16.  The
   parser validates the module and fills Symbols; it does not build an AST or
   emit code yet.  Errors record the first failing token's position. *)

  IMPORT Tokens, Source, Scanner, Symbols;

  VAR
    cur: Tokens.Token;
    errCount, errCode, errLine, errCol: INTEGER;
    modStart, modLen: INTEGER;

  PROCEDURE NameEq(s1, l1, s2, l2: INTEGER): BOOLEAN;
    VAR i, ok: INTEGER;
  BEGIN
    IF l1 # l2 THEN RETURN FALSE END;
    ok := 1;
    FOR i := 0 TO l1 - 1 DO
      IF ok = 1 THEN
        IF Source.CharAt(s1 + i) # Source.CharAt(s2 + i) THEN ok := 0 END
      END
    END;
    RETURN ok = 1
  END NameEq;

  PROCEDURE Advance;
  BEGIN
    Scanner.Next(cur)
  END Advance;

  PROCEDURE Fail(code: INTEGER);
  BEGIN
    IF errCount = 0 THEN
      errCode := code;
      errLine := cur.line;
      errCol := cur.col
    END;
    errCount := errCount + 1
  END Fail;

  PROCEDURE IsKw(id: INTEGER): BOOLEAN;
  BEGIN
    IF cur.kind = Tokens.Keyword THEN RETURN cur.id = id END;
    RETURN FALSE
  END IsKw;

  PROCEDURE IsOp(id: INTEGER): BOOLEAN;
  BEGIN
    IF cur.kind = Tokens.Operator THEN RETURN cur.id = id END;
    IF cur.kind = Tokens.Punct THEN RETURN cur.id = id END;
    RETURN FALSE
  END IsOp;

  PROCEDURE ExpectKw(id, code: INTEGER);
  BEGIN
    IF IsKw(id) THEN Advance ELSE Fail(code) END
  END ExpectKw;

  PROCEDURE ExpectOp(id, code: INTEGER);
  BEGIN
    IF IsOp(id) THEN Advance ELSE Fail(code) END
  END ExpectOp;

  PROCEDURE ExpectIdent(VAR start, len: INTEGER; code: INTEGER);
  BEGIN
    IF cur.kind = Tokens.Ident THEN
      start := cur.start;
      len := cur.len;
      Advance
    ELSE
      Fail(code)
    END
  END ExpectIdent;

  PROCEDURE IsTerminator(): BOOLEAN;
  BEGIN
    IF cur.kind = Tokens.Eof THEN RETURN TRUE END;
    IF IsKw(Tokens.KwEnd) THEN RETURN TRUE END;
    IF IsKw(Tokens.KwElse) THEN RETURN TRUE END;
    IF IsKw(Tokens.KwElsif) THEN RETURN TRUE END;
    IF IsKw(Tokens.KwUntil) THEN RETURN TRUE END;
    RETURN FALSE
  END IsTerminator;

  PROCEDURE ParseQualIdent;
    VAR s, l: INTEGER;
  BEGIN
    IF errCount > 0 THEN RETURN END;
    ExpectIdent(s, l, 100);
    IF errCount = 0 THEN
      IF IsOp(Tokens.ChDot) THEN
        Advance;
        ExpectIdent(s, l, 101)
      END
    END
  END ParseQualIdent;

  PROCEDURE^ ParseExpr;
  PROCEDURE^ ParseType;

  PROCEDURE ParseActualList;
  BEGIN
    IF errCount > 0 THEN RETURN END;
    IF IsOp(Tokens.ChRParen) THEN RETURN END;
    LOOP
      IF errCount > 0 THEN EXIT END;
      ParseExpr;
      IF errCount > 0 THEN EXIT END;
      IF IsOp(Tokens.ChComma) THEN Advance ELSE EXIT END
    END
  END ParseActualList;

  PROCEDURE ParseDesignator;
    VAR s, l: INTEGER;
  BEGIN
    IF errCount > 0 THEN RETURN END;
    IF cur.kind # Tokens.Ident THEN
      Fail(110);
      RETURN
    END;
    Advance;
    LOOP
      IF errCount > 0 THEN EXIT END;
      IF IsOp(Tokens.ChDot) THEN
        Advance;
        ExpectIdent(s, l, 111)
      ELSIF IsOp(Tokens.ChLBrack) THEN
        Advance;
        ParseExpr;
        ExpectOp(Tokens.ChRBrack, 112)
      ELSIF IsOp(Tokens.ChDeref) THEN
        Advance
      ELSE
        EXIT
      END
    END
  END ParseDesignator;

  PROCEDURE ParseFactor;
  BEGIN
    IF errCount > 0 THEN RETURN END;
    IF cur.kind = Tokens.Number THEN
      Advance
    ELSIF cur.kind = Tokens.CharLit THEN
      Advance
    ELSIF cur.kind = Tokens.String THEN
      Advance
    ELSIF IsKw(Tokens.KwNil) THEN
      Advance
    ELSIF IsKw(Tokens.KwTrue) THEN
      Advance
    ELSIF IsKw(Tokens.KwFalse) THEN
      Advance
    ELSIF IsOp(Tokens.ChLParen) THEN
      Advance;
      ParseExpr;
      ExpectOp(Tokens.ChRParen, 120)
    ELSIF IsOp(Tokens.ChTilde) THEN
      Advance;
      ParseFactor
    ELSIF IsKw(Tokens.KwNot) THEN
      Advance;
      ParseFactor
    ELSIF IsOp(Tokens.ChPlus) THEN
      Advance;
      ParseFactor
    ELSIF IsOp(Tokens.ChMinus) THEN
      Advance;
      ParseFactor
    ELSIF cur.kind = Tokens.Ident THEN
      ParseDesignator;
      IF errCount = 0 THEN
        IF IsOp(Tokens.ChLParen) THEN
          Advance;
          ParseActualList;
          ExpectOp(Tokens.ChRParen, 121)
        END
      END
    ELSE
      Fail(122)
    END
  END ParseFactor;

  PROCEDURE ParseTerm;
    VAR more: BOOLEAN;
  BEGIN
    IF errCount > 0 THEN RETURN END;
    ParseFactor;
    LOOP
      IF errCount > 0 THEN EXIT END;
      more := FALSE;
      IF IsOp(Tokens.ChStar) THEN more := TRUE
      ELSIF IsOp(Tokens.ChSlash) THEN more := TRUE
      ELSIF IsKw(Tokens.KwDiv) THEN more := TRUE
      ELSIF IsKw(Tokens.KwMod) THEN more := TRUE
      ELSIF IsKw(Tokens.KwAnd) THEN more := TRUE
      ELSIF IsOp(Tokens.ChAmp) THEN more := TRUE
      END;
      IF more THEN
        Advance;
        ParseFactor
      ELSE
        EXIT
      END
    END
  END ParseTerm;

  PROCEDURE ParseSimple;
    VAR more: BOOLEAN;
  BEGIN
    IF errCount > 0 THEN RETURN END;
    ParseTerm;
    LOOP
      IF errCount > 0 THEN EXIT END;
      more := FALSE;
      IF IsOp(Tokens.ChPlus) THEN more := TRUE
      ELSIF IsOp(Tokens.ChMinus) THEN more := TRUE
      ELSIF IsKw(Tokens.KwOr) THEN more := TRUE
      END;
      IF more THEN
        Advance;
        ParseTerm
      ELSE
        EXIT
      END
    END
  END ParseSimple;

  PROCEDURE ParseExpr;
    VAR more: BOOLEAN;
  BEGIN
    IF errCount > 0 THEN RETURN END;
    ParseSimple;
    IF errCount = 0 THEN
      more := FALSE;
      IF IsOp(Tokens.ChEq) THEN more := TRUE
      ELSIF IsOp(Tokens.ChNe) THEN more := TRUE
      ELSIF IsOp(Tokens.ChLt) THEN more := TRUE
      ELSIF IsOp(Tokens.LE) THEN more := TRUE
      ELSIF IsOp(Tokens.ChGt) THEN more := TRUE
      ELSIF IsOp(Tokens.GE) THEN more := TRUE
      ELSIF IsKw(Tokens.KwIn) THEN more := TRUE
      ELSIF IsKw(Tokens.KwIs) THEN more := TRUE
      END;
      IF more THEN
        Advance;
        ParseSimple
      END
    END
  END ParseExpr;

  PROCEDURE ParseFieldList;
    VAR s, l: INTEGER; more: BOOLEAN;
  BEGIN
    IF errCount > 0 THEN RETURN END;
    ExpectIdent(s, l, 130);
    IF errCount = 0 THEN
      IF IsOp(Tokens.ChStar) THEN Advance END
    END;
    more := TRUE;
    WHILE more DO
      IF errCount > 0 THEN
        more := FALSE
      ELSIF IsOp(Tokens.ChComma) THEN
        Advance;
        ExpectIdent(s, l, 131);
        IF errCount = 0 THEN
          IF IsOp(Tokens.ChStar) THEN Advance END
        END
      ELSE
        more := FALSE
      END
    END;
    ExpectOp(Tokens.ChColon, 132);
    ParseType;
    IF errCount = 0 THEN
      IF IsOp(Tokens.ChSemi) THEN Advance END
    END
  END ParseFieldList;

  PROCEDURE ParseType;
    VAR s, l: INTEGER;
  BEGIN
    IF errCount > 0 THEN RETURN END;
    IF IsKw(Tokens.KwPointer) THEN
      Advance;
      ExpectKw(Tokens.KwTo, 140);
      ParseType
    ELSIF IsKw(Tokens.KwRecord) THEN
      Advance;
      IF IsOp(Tokens.ChLParen) THEN
        Advance;
        ParseQualIdent;
        ExpectOp(Tokens.ChRParen, 141)
      END;
      LOOP
        IF errCount > 0 THEN EXIT END;
        IF IsKw(Tokens.KwEnd) THEN
          Advance;
          EXIT
        END;
        ParseFieldList
      END
    ELSIF IsKw(Tokens.KwArray) THEN
      Advance;
      IF IsKw(Tokens.KwOf) THEN
      ELSE
        ParseExpr
      END;
      ExpectKw(Tokens.KwOf, 142);
      ParseType
    ELSE
      ExpectIdent(s, l, 143);
      IF errCount = 0 THEN
        IF IsOp(Tokens.ChDot) THEN
          Advance;
          ExpectIdent(s, l, 144)
        END
      END
    END
  END ParseType;

  PROCEDURE ParseImportDecls;
    VAR s, l, line, col: INTEGER;
  BEGIN
    Advance; (* IMPORT *)
    LOOP
      IF errCount > 0 THEN EXIT END;
      IF cur.kind # Tokens.Ident THEN
        Fail(150);
        EXIT
      END;
      s := cur.start; l := cur.len; line := cur.line; col := cur.col;
      Advance;
      IF IsOp(Tokens.Assign) THEN
        Advance;
        ExpectIdent(s, l, 151)
      END;
      IF errCount = 0 THEN
        Symbols.Add(Symbols.SymImport, s, l, line, col)
      END;
      IF errCount = 0 THEN
        IF IsOp(Tokens.ChComma) THEN
          Advance
        ELSE
          ExpectOp(Tokens.ChSemi, 152);
          EXIT
        END
      END
    END
  END ParseImportDecls;

  PROCEDURE ParseConstDecls;
    VAR s, l, line, col: INTEGER;
  BEGIN
    Advance; (* CONST *)
    LOOP
      IF errCount > 0 THEN EXIT END;
      IF cur.kind # Tokens.Ident THEN EXIT END;
      s := cur.start; l := cur.len; line := cur.line; col := cur.col;
      Advance;
      IF IsOp(Tokens.ChStar) THEN Advance END;
      Symbols.Add(Symbols.SymConst, s, l, line, col);
      ExpectOp(Tokens.ChEq, 160);
      ParseExpr;
      ExpectOp(Tokens.ChSemi, 161)
    END
  END ParseConstDecls;

  PROCEDURE ParseTypeDecls;
    VAR s, l, line, col: INTEGER;
  BEGIN
    Advance; (* TYPE *)
    LOOP
      IF errCount > 0 THEN EXIT END;
      IF cur.kind # Tokens.Ident THEN EXIT END;
      s := cur.start; l := cur.len; line := cur.line; col := cur.col;
      Advance;
      IF IsOp(Tokens.ChStar) THEN Advance END;
      Symbols.Add(Symbols.SymType, s, l, line, col);
      ExpectOp(Tokens.ChEq, 170);
      ParseType;
      ExpectOp(Tokens.ChSemi, 171)
    END
  END ParseTypeDecls;

  PROCEDURE ParseVarDecls;
    VAR s, l, line, col: INTEGER; more: BOOLEAN;
  BEGIN
    Advance; (* VAR *)
    LOOP
      IF errCount > 0 THEN EXIT END;
      IF cur.kind # Tokens.Ident THEN EXIT END;
      line := cur.line; col := cur.col;
      more := TRUE;
      WHILE more DO
        IF errCount > 0 THEN
          more := FALSE
        ELSIF cur.kind # Tokens.Ident THEN
          Fail(180);
          more := FALSE
        ELSE
          s := cur.start; l := cur.len;
          Advance;
          IF IsOp(Tokens.ChStar) THEN Advance END;
          Symbols.Add(Symbols.SymVar, s, l, line, col);
          IF IsOp(Tokens.ChComma) THEN Advance ELSE more := FALSE END
        END
      END;
      ExpectOp(Tokens.ChColon, 181);
      ParseType;
      ExpectOp(Tokens.ChSemi, 182)
    END
  END ParseVarDecls;

  PROCEDURE ParseFormalParams;
    VAR s, l, line, col: INTEGER; more: BOOLEAN;
  BEGIN
    (* current token is just after '(' *)
    LOOP
      IF errCount > 0 THEN EXIT END;
      IF IsOp(Tokens.ChRParen) THEN
        Advance;
        EXIT
      END;
      IF IsKw(Tokens.KwVar) THEN Advance END;
      more := TRUE;
      WHILE more DO
        IF errCount > 0 THEN
          more := FALSE
        ELSIF cur.kind # Tokens.Ident THEN
          Fail(190);
          more := FALSE
        ELSE
          s := cur.start; l := cur.len; line := cur.line; col := cur.col;
          Advance;
          IF IsOp(Tokens.ChStar) THEN Advance END;
          Symbols.Add(Symbols.SymParam, s, l, line, col);
          IF IsOp(Tokens.ChComma) THEN Advance ELSE more := FALSE END
        END
      END;
      ExpectOp(Tokens.ChColon, 191);
      ParseType;
      IF errCount = 0 THEN
        IF IsOp(Tokens.ChSemi) THEN Advance END
      END
    END
  END ParseFormalParams;

  PROCEDURE^ ParseProcDecl;

  PROCEDURE ParseDecls;
  BEGIN
    LOOP
      IF errCount > 0 THEN EXIT END;
      IF IsKw(Tokens.KwImport) THEN ParseImportDecls
      ELSIF IsKw(Tokens.KwConst) THEN ParseConstDecls
      ELSIF IsKw(Tokens.KwType) THEN ParseTypeDecls
      ELSIF IsKw(Tokens.KwVar) THEN ParseVarDecls
      ELSIF IsKw(Tokens.KwProcedure) THEN ParseProcDecl
      ELSE EXIT
      END
    END
  END ParseDecls;

  PROCEDURE^ ParseStatement;
  PROCEDURE^ ParseStmtSeq;

  PROCEDURE ParseStatement;
    VAR s, l: INTEGER; more: BOOLEAN;
  BEGIN
    IF errCount > 0 THEN RETURN END;
    IF IsKw(Tokens.KwIf) THEN
      Advance;
      ParseExpr;
      ExpectKw(Tokens.KwThen, 200);
      ParseStmtSeq;
      LOOP
        IF errCount > 0 THEN EXIT END;
        IF IsKw(Tokens.KwElsif) THEN
          Advance;
          ParseExpr;
          ExpectKw(Tokens.KwThen, 201);
          ParseStmtSeq
        ELSE
          EXIT
        END
      END;
      IF errCount = 0 THEN
        IF IsKw(Tokens.KwElse) THEN
          Advance;
          ParseStmtSeq
        END
      END;
      ExpectKw(Tokens.KwEnd, 202)
    ELSIF IsKw(Tokens.KwWhile) THEN
      Advance;
      ParseExpr;
      ExpectKw(Tokens.KwDo, 203);
      ParseStmtSeq;
      ExpectKw(Tokens.KwEnd, 204)
    ELSIF IsKw(Tokens.KwRepeat) THEN
      Advance;
      ParseStmtSeq;
      ExpectKw(Tokens.KwUntil, 205);
      ParseExpr
    ELSIF IsKw(Tokens.KwFor) THEN
      Advance;
      ExpectIdent(s, l, 206);
      ExpectOp(Tokens.Assign, 207);
      ParseExpr;
      ExpectKw(Tokens.KwTo, 208);
      ParseExpr;
      IF errCount = 0 THEN
        IF IsKw(Tokens.KwBy) THEN
          Advance;
          ParseExpr
        END
      END;
      ExpectKw(Tokens.KwDo, 209);
      ParseStmtSeq;
      ExpectKw(Tokens.KwEnd, 210)
    ELSIF IsKw(Tokens.KwLoop) THEN
      Advance;
      ParseStmtSeq;
      ExpectKw(Tokens.KwEnd, 211)
    ELSIF IsKw(Tokens.KwExit) THEN
      Advance
    ELSIF IsKw(Tokens.KwReturn) THEN
      Advance;
      more := TRUE;
      IF IsTerminator() THEN more := FALSE END;
      IF IsOp(Tokens.ChSemi) THEN more := FALSE END;
      IF more THEN ParseExpr END
    ELSE
      ParseDesignator;
      IF errCount = 0 THEN
        IF IsOp(Tokens.Assign) THEN
          Advance;
          ParseExpr
        ELSIF IsOp(Tokens.ChLParen) THEN
          Advance;
          ParseActualList;
          ExpectOp(Tokens.ChRParen, 212)
        END
      END
    END
  END ParseStatement;

  PROCEDURE ParseStmtSeq;
  BEGIN
    LOOP
      IF errCount > 0 THEN EXIT END;
      IF IsTerminator() THEN EXIT END;
      ParseStatement;
      IF errCount = 0 THEN
        IF IsOp(Tokens.ChSemi) THEN
          Advance
        ELSIF IsTerminator() THEN
          EXIT
        ELSE
          Fail(220)
        END
      END
    END
  END ParseStmtSeq;

  PROCEDURE ParseProcDecl;
    VAR s, l, eS, eL, line, col, savedScope: INTEGER; forward: BOOLEAN;
  BEGIN
    IF errCount > 0 THEN RETURN END;
    Advance; (* PROCEDURE *)
    forward := FALSE;
    IF IsOp(Tokens.ChDeref) THEN
      Advance;
      forward := TRUE
    END;
    line := cur.line; col := cur.col;
    ExpectIdent(s, l, 230);
    IF errCount = 0 THEN
      IF IsOp(Tokens.ChStar) THEN Advance END;
      Symbols.Add(Symbols.SymProc, s, l, line, col)
    END;
    savedScope := Symbols.Scope();
    Symbols.SetScope(savedScope + 1);
    IF errCount = 0 THEN
      IF IsOp(Tokens.ChLParen) THEN
        Advance;
        ParseFormalParams
      END
    END;
    IF errCount = 0 THEN
      IF IsOp(Tokens.ChColon) THEN
        Advance;
        ParseType
      END
    END;
    ExpectOp(Tokens.ChSemi, 231);
    IF forward THEN
      Symbols.SetScope(savedScope)
    ELSE
      ParseDecls;
      IF errCount = 0 THEN
        IF IsKw(Tokens.KwBegin) THEN
          Advance;
          ParseStmtSeq
        END
      END;
      ExpectKw(Tokens.KwEnd, 232);
      ExpectIdent(eS, eL, 233);
      IF errCount = 0 THEN
        IF NameEq(s, l, eS, eL) = FALSE THEN Fail(234) END
      END;
      IF errCount = 0 THEN
        IF IsOp(Tokens.ChSemi) THEN Advance END
      END;
      Symbols.SetScope(savedScope)
    END
  END ParseProcDecl;

  PROCEDURE ParseProgram*;
    VAR s, l, eS, eL, line, col: INTEGER;
  BEGIN
    errCount := 0;
    errCode := 0;
    errLine := 1;
    errCol := 1;
    Symbols.Reset;
    Scanner.Init;
    Advance;
    ExpectKw(Tokens.KwModule, 1);
    line := cur.line; col := cur.col;
    ExpectIdent(s, l, 2);
    modStart := s;
    modLen := l;
    IF errCount = 0 THEN
      Symbols.Add(Symbols.SymModule, s, l, line, col)
    END;
    ExpectOp(Tokens.ChSemi, 3);
    ParseDecls;
    IF errCount = 0 THEN
      IF IsKw(Tokens.KwBegin) THEN
        Advance;
        ParseStmtSeq
      END
    END;
    ExpectKw(Tokens.KwEnd, 4);
    ExpectIdent(eS, eL, 6);
    IF errCount = 0 THEN
      IF NameEq(modStart, modLen, eS, eL) = FALSE THEN Fail(7) END
    END;
    IF errCount = 0 THEN
      ExpectOp(Tokens.ChDot, 8)
    END;
    IF errCount = 0 THEN
      IF cur.kind # Tokens.Eof THEN Fail(9) END
    END
  END ParseProgram;

  PROCEDURE Errors*(): INTEGER;
  BEGIN
    RETURN errCount
  END Errors;

  PROCEDURE ErrorCode*(): INTEGER;
  BEGIN
    RETURN errCode
  END ErrorCode;

  PROCEDURE ErrorLine*(): INTEGER;
  BEGIN
    RETURN errLine
  END ErrorLine;

  PROCEDURE ErrorCol*(): INTEGER;
  BEGIN
    RETURN errCol
  END ErrorCol;

END Parser.
