MODULE Parser;
(* M4 recursive-descent parser for the Oberon-2 surface used by ood16.  The
   parser validates the module, fills Symbols and builds Ast nodes for module
   body expressions/statements.  Errors record the first failing token. *)

  IMPORT Tokens, Source, Scanner, Symbols, Ast;

  VAR
    cur: Tokens.Token;
    errCount, errCode, errLine, errCol: INTEGER;
    modStart, modLen, lastNode, bodyRoot, curOwner, curProc: INTEGER;

  PROCEDURE LitValue(start, len: INTEGER): INTEGER;
    VAR i, limit, v, c, isHex, digit: INTEGER;
  BEGIN
    isHex := 0;
    limit := len;
    IF len > 0 THEN
      c := ORD(Source.CharAt(start + len - 1));
      IF c = 72 THEN
        isHex := 1; limit := len - 1
      ELSIF c = 104 THEN
        isHex := 1; limit := len - 1
      ELSIF c = 88 THEN
        isHex := 1; limit := len - 1
      ELSIF c = 120 THEN
        isHex := 1; limit := len - 1
      END
    END;
    v := 0;
    i := 0;
    WHILE i < limit DO
      c := ORD(Source.CharAt(start + i));
      IF c >= 48 THEN
        IF c <= 57 THEN digit := c - 48
        ELSIF c >= 65 THEN
          IF c <= 70 THEN digit := c - 55
          ELSIF c >= 97 THEN
            IF c <= 102 THEN digit := c - 87
            ELSE digit := 0 END
          ELSE digit := 0 END
        ELSE digit := 0 END
      ELSE digit := 0 END;
      IF isHex = 1 THEN v := v * 16 + digit ELSE v := v * 10 + digit END;
      i := i + 1
    END;
    RETURN v
  END LitValue;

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
  PROCEDURE^ ParseType(): INTEGER;

  PROCEDURE ParseActualList;
    VAR head, tail, arg, expr: INTEGER;
  BEGIN
    head := 0; tail := 0;
    IF errCount > 0 THEN lastNode := 0; RETURN END;
    IF IsOp(Tokens.ChRParen) THEN lastNode := 0; RETURN END;
    LOOP
      IF errCount > 0 THEN EXIT END;
      ParseExpr;
      expr := lastNode;
      IF errCount > 0 THEN EXIT END;
      IF expr # 0 THEN
        arg := Ast.New(Ast.Arg, expr, 0, 0, 0, 0);
        IF arg # 0 THEN
          IF head = 0 THEN head := arg
          ELSE Ast.SetB(tail, arg) END;
          tail := arg
        END
      END;
      IF IsOp(Tokens.ChComma) THEN Advance ELSE EXIT END
    END;
    lastNode := head
  END ParseActualList;

  PROCEDURE ParseDesignator;
    VAR s, l, node, idx, sym: INTEGER;
  BEGIN
    IF errCount > 0 THEN lastNode := 0; RETURN END;
    IF cur.kind # Tokens.Ident THEN
      Fail(110);
      lastNode := 0;
      RETURN
    END;
    s := cur.start; l := cur.len;
    sym := Symbols.Find(s, l);
    node := Ast.New(Ast.Ident, sym, s, l, 0, 0);
    Advance;
    LOOP
      IF errCount > 0 THEN EXIT END;
      IF IsOp(Tokens.ChDot) THEN
        Advance;
        ExpectIdent(s, l, 111);
        node := Ast.New(Ast.Field, node, s, l, 0, 0)
      ELSIF IsOp(Tokens.ChLBrack) THEN
        Advance;
        ParseExpr;
        idx := lastNode;
        ExpectOp(Tokens.ChRBrack, 112);
        node := Ast.New(Ast.Index, node, idx, 0, 0, 0)
      ELSIF IsOp(Tokens.ChDeref) THEN
        Advance;
        node := Ast.New(Ast.Deref, node, 0, 0, 0, 0)
      ELSE
        EXIT
      END
    END;
    lastNode := node
  END ParseDesignator;

  PROCEDURE ParseFactor;
    VAR op, s, l, node, args: INTEGER;
  BEGIN
    IF errCount > 0 THEN lastNode := 0; RETURN END;
    IF cur.kind = Tokens.Number THEN
      node := Ast.New(Ast.IntLit, LitValue(cur.start, cur.len), 0, 0, 0, 0);
      Advance; lastNode := node
    ELSIF cur.kind = Tokens.CharLit THEN
      node := Ast.New(Ast.IntLit, LitValue(cur.start, cur.len), 0, 0, 0, 0);
      Advance; lastNode := node
    ELSIF cur.kind = Tokens.String THEN
      s := cur.start; l := cur.len;
      node := Ast.New(Ast.StringLit, s, l, 0, 0, 0);
      Advance; lastNode := node
    ELSIF IsKw(Tokens.KwNil) THEN
      node := Ast.New(Ast.IntLit, 0, 0, 0, 0, 0);
      Advance; lastNode := node
    ELSIF IsKw(Tokens.KwTrue) THEN
      node := Ast.New(Ast.IntLit, 1, 0, 0, 0, 0);
      Advance; lastNode := node
    ELSIF IsKw(Tokens.KwFalse) THEN
      node := Ast.New(Ast.IntLit, 0, 0, 0, 0, 0);
      Advance; lastNode := node
    ELSIF IsOp(Tokens.ChLParen) THEN
      Advance;
      ParseExpr;
      ExpectOp(Tokens.ChRParen, 120)
    ELSIF IsOp(Tokens.ChTilde) THEN
      Advance; ParseFactor;
      lastNode := Ast.New(Ast.Unary, Tokens.ChTilde, lastNode, 0, 0, 0)
    ELSIF IsKw(Tokens.KwNot) THEN
      Advance; ParseFactor;
      lastNode := Ast.New(Ast.Unary, Tokens.ChTilde, lastNode, 0, 0, 0)
    ELSIF IsOp(Tokens.ChPlus) THEN
      Advance; ParseFactor
    ELSIF IsOp(Tokens.ChMinus) THEN
      Advance; ParseFactor;
      lastNode := Ast.New(Ast.Unary, Tokens.ChMinus, lastNode, 0, 0, 0)
    ELSIF cur.kind = Tokens.Ident THEN
      ParseDesignator;
      IF errCount = 0 THEN
        IF IsOp(Tokens.ChLParen) THEN
          node := lastNode;
          Advance;
          ParseActualList;
          args := lastNode;
          ExpectOp(Tokens.ChRParen, 121);
          lastNode := Ast.New(Ast.Call, node, args, 0, 0, 0)
        END
      END
    ELSE
      Fail(122); lastNode := 0
    END
  END ParseFactor;

  PROCEDURE ParseTerm;
    VAR more: BOOLEAN; op, left, right: INTEGER;
  BEGIN
    IF errCount > 0 THEN RETURN END;
    ParseFactor;
    left := lastNode;
    LOOP
      IF errCount > 0 THEN EXIT END;
      more := FALSE;
      IF IsOp(Tokens.ChStar) THEN more := TRUE; op := Tokens.ChStar
      ELSIF IsOp(Tokens.ChSlash) THEN more := TRUE; op := Tokens.ChSlash
      ELSIF IsKw(Tokens.KwDiv) THEN more := TRUE; op := Tokens.KwDiv
      ELSIF IsKw(Tokens.KwMod) THEN more := TRUE; op := Tokens.KwMod
      ELSIF IsKw(Tokens.KwAnd) THEN more := TRUE; op := Tokens.KwAnd
      ELSIF IsOp(Tokens.ChAmp) THEN more := TRUE; op := Tokens.ChAmp
      END;
      IF more THEN
        Advance;
        ParseFactor;
        right := lastNode;
        left := Ast.New(Ast.Binary, op, left, right, 0, 0)
      ELSE
        EXIT
      END
    END;
    lastNode := left
  END ParseTerm;

  PROCEDURE ParseSimple;
    VAR more: BOOLEAN; op, left, right: INTEGER;
  BEGIN
    IF errCount > 0 THEN RETURN END;
    ParseTerm;
    left := lastNode;
    LOOP
      IF errCount > 0 THEN EXIT END;
      more := FALSE;
      IF IsOp(Tokens.ChPlus) THEN more := TRUE; op := Tokens.ChPlus
      ELSIF IsOp(Tokens.ChMinus) THEN more := TRUE; op := Tokens.ChMinus
      ELSIF IsKw(Tokens.KwOr) THEN more := TRUE; op := Tokens.KwOr
      END;
      IF more THEN
        Advance;
        ParseTerm;
        right := lastNode;
        left := Ast.New(Ast.Binary, op, left, right, 0, 0)
      ELSE
        EXIT
      END
    END;
    lastNode := left
  END ParseSimple;

  PROCEDURE AtChar(start, pos, code: INTEGER): BOOLEAN;
  BEGIN
    RETURN ORD(Source.CharAt(start + pos)) = code
  END AtChar;

  PROCEDURE ConstValue(n: INTEGER): INTEGER;
  BEGIN
    IF n # 0 THEN
      IF Ast.Kind(n) = Ast.IntLit THEN RETURN Ast.A(n) END
    END;
    RETURN 0
  END ConstValue;

  PROCEDURE ResolveTypeName(s, l: INTEGER): INTEGER;
    VAR sym: INTEGER;
  BEGIN
    IF l = 7 THEN
      IF AtChar(s, 0, 73) THEN
        IF AtChar(s, 1, 78) THEN
          IF AtChar(s, 2, 84) THEN
            IF AtChar(s, 3, 69) THEN
              IF AtChar(s, 4, 71) THEN
                IF AtChar(s, 5, 69) THEN
                  IF AtChar(s, 6, 82) THEN RETURN Symbols.TyInt END
                END
              END
            END
          END
        END
      ELSIF AtChar(s, 0, 66) THEN
        IF AtChar(s, 1, 79) THEN
          IF AtChar(s, 2, 79) THEN
            IF AtChar(s, 3, 76) THEN
              IF AtChar(s, 4, 69) THEN
                IF AtChar(s, 5, 65) THEN
                  IF AtChar(s, 6, 78) THEN RETURN Symbols.TyBool END
                END
              END
            END
          END
        END
      END
    ELSIF l = 4 THEN
      IF AtChar(s, 0, 67) THEN
        IF AtChar(s, 1, 72) THEN
          IF AtChar(s, 2, 65) THEN
            IF AtChar(s, 3, 82) THEN RETURN Symbols.TyChar END
          END
        END
      ELSIF AtChar(s, 0, 66) THEN
        IF AtChar(s, 1, 89) THEN
          IF AtChar(s, 2, 84) THEN
            IF AtChar(s, 3, 69) THEN RETURN Symbols.TyByte END
          END
        END
      END
    END;
    sym := Symbols.Find(s, l);
    IF sym >= 0 THEN
      IF Symbols.Kind(sym) = Symbols.SymType THEN
        IF Symbols.TypeId(sym) # 0 THEN RETURN Symbols.TypeId(sym) END
      END
    END;
    RETURN Symbols.TyNone
  END ResolveTypeName;

  PROCEDURE ParseExpr;
    VAR more: BOOLEAN; op, left, right: INTEGER;
  BEGIN
    IF errCount > 0 THEN RETURN END;
    ParseSimple;
    left := lastNode;
    IF errCount = 0 THEN
      more := FALSE;
      IF IsOp(Tokens.ChEq) THEN more := TRUE; op := Tokens.ChEq
      ELSIF IsOp(Tokens.ChNe) THEN more := TRUE; op := Tokens.ChNe
      ELSIF IsOp(Tokens.ChLt) THEN more := TRUE; op := Tokens.ChLt
      ELSIF IsOp(Tokens.LE) THEN more := TRUE; op := Tokens.LE
      ELSIF IsOp(Tokens.ChGt) THEN more := TRUE; op := Tokens.ChGt
      ELSIF IsOp(Tokens.GE) THEN more := TRUE; op := Tokens.GE
      ELSIF IsKw(Tokens.KwIn) THEN more := TRUE; op := Tokens.KwIn
      ELSIF IsKw(Tokens.KwIs) THEN more := TRUE; op := Tokens.KwIs
      END;
      IF more THEN
        Advance;
        ParseSimple;
        right := lastNode;
        left := Ast.New(Ast.Binary, op, left, right, 0, 0)
      END
    END;
    lastNode := left
  END ParseExpr;

  PROCEDURE ParseFieldList(recType: INTEGER);
    VAR s, l, firstField, i, tid, sz, off: INTEGER; more: BOOLEAN;
  BEGIN
    IF errCount > 0 THEN RETURN END;
    firstField := Symbols.FieldCount();
    more := TRUE;
    WHILE more DO
      IF errCount > 0 THEN
        more := FALSE
      ELSIF cur.kind # Tokens.Ident THEN
        Fail(130);
        more := FALSE
      ELSE
        s := cur.start; l := cur.len;
        Advance;
        IF IsOp(Tokens.ChStar) THEN Advance END;
        Symbols.AddField(recType, s, l);
        IF IsOp(Tokens.ChComma) THEN Advance ELSE more := FALSE END
      END
    END;
    ExpectOp(Tokens.ChColon, 132);
    tid := ParseType();
    IF errCount = 0 THEN
      sz := Symbols.TypeSize(tid);
      IF sz < 1 THEN sz := 1 END;
      off := Symbols.TypeSize(recType);
      i := firstField;
      WHILE i < Symbols.FieldCount() DO
        Symbols.SetFieldType(i, tid);
        Symbols.SetFieldOffset(i, off);
        off := off + sz;
        i := i + 1
      END;
      Symbols.SetTypeSize(recType, off)
    END;
    IF errCount = 0 THEN
      IF IsOp(Tokens.ChSemi) THEN Advance END
    END
  END ParseFieldList;

  PROCEDURE ParseType(): INTEGER;
    VAR s, l, s2, l2, inner, recId, olen, esz, tid: INTEGER;
  BEGIN
    IF errCount > 0 THEN RETURN Symbols.TyNone END;
    IF IsKw(Tokens.KwPointer) THEN
      Advance;
      ExpectKw(Tokens.KwTo, 140);
      inner := ParseType();
      tid := Symbols.NewType(Symbols.KindPointer, 1, inner, 0);
      RETURN tid
    ELSIF IsKw(Tokens.KwRecord) THEN
      Advance;
      IF IsOp(Tokens.ChLParen) THEN
        Advance;
        ParseQualIdent;
        ExpectOp(Tokens.ChRParen, 141)
      END;
      recId := Symbols.NewType(Symbols.KindRecord, 0, 0, 0);
      LOOP
        IF errCount > 0 THEN EXIT END;
        IF IsKw(Tokens.KwEnd) THEN
          Advance;
          EXIT
        END;
        ParseFieldList(recId)
      END;
      RETURN recId
    ELSIF IsKw(Tokens.KwArray) THEN
      Advance;
      olen := 0;
      IF IsKw(Tokens.KwOf) THEN
        olen := 0
      ELSE
        ParseExpr;
        olen := ConstValue(lastNode)
      END;
      ExpectKw(Tokens.KwOf, 142);
      inner := ParseType();
      esz := Symbols.TypeSize(inner);
      IF esz < 1 THEN esz := 1 END;
      IF olen < 0 THEN olen := 0 END;
      tid := Symbols.NewType(Symbols.KindArray, esz * olen, inner, olen);
      RETURN tid
    ELSE
      ExpectIdent(s, l, 143);
      IF errCount = 0 THEN
        IF IsOp(Tokens.ChDot) THEN
          Advance;
          ExpectIdent(s2, l2, 144);
          RETURN Symbols.TyNone
        END;
        RETURN ResolveTypeName(s, l)
      END;
      RETURN Symbols.TyNone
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
    VAR s, l, line, col, tid: INTEGER;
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
      tid := ParseType();
      IF errCount = 0 THEN Symbols.SetTypeId(Symbols.LastIndex(), tid) END;
      ExpectOp(Tokens.ChSemi, 171)
    END
  END ParseTypeDecls;

  PROCEDURE ParseVarDecls;
    VAR s, l, line, col, firstSym, i, tid, sz, off: INTEGER; more: BOOLEAN;
  BEGIN
    Advance; (* VAR *)
    LOOP
      IF errCount > 0 THEN EXIT END;
      IF cur.kind # Tokens.Ident THEN EXIT END;
      line := cur.line; col := cur.col;
      firstSym := Symbols.Count();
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
      tid := ParseType();
      ExpectOp(Tokens.ChSemi, 182);
      IF errCount = 0 THEN
        sz := Symbols.TypeSize(tid);
        IF sz < 1 THEN sz := 1 END;
        i := firstSym;
        WHILE i < Symbols.Count() DO
          IF Symbols.Kind(i) = Symbols.SymVar THEN
            Symbols.SetTypeId(i, tid);
            IF Symbols.Scope() = 0 THEN
              off := Symbols.DataCells();
              Symbols.SetOffset(i, off);
              Symbols.SetDataCells(off + sz)
            ELSE
              off := Symbols.LocalCount(curProc) + sz;
              Symbols.SetLocalCount(curProc, off);
              Symbols.SetOffset(i, 0 - off)
            END
          END;
          i := i + 1
        END
      END
    END
  END ParseVarDecls;

  PROCEDURE ParseFormalParams;
    VAR s, l, line, col, isVar, cnt, firstSym, i, tid: INTEGER; more: BOOLEAN;
  BEGIN
    (* current token is just after '(' *)
    cnt := 0;
    LOOP
      IF errCount > 0 THEN EXIT END;
      IF IsOp(Tokens.ChRParen) THEN
        Advance;
        EXIT
      END;
      isVar := 0;
      IF IsKw(Tokens.KwVar) THEN Advance; isVar := 1 END;
      firstSym := Symbols.Count();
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
          Symbols.SetVarPar(Symbols.LastIndex(), isVar);
          cnt := cnt + 1;
          IF IsOp(Tokens.ChComma) THEN Advance ELSE more := FALSE END
        END
      END;
      ExpectOp(Tokens.ChColon, 191);
      tid := ParseType();
      IF errCount = 0 THEN
        i := firstSym;
        WHILE i < Symbols.Count() DO
          IF Symbols.Kind(i) = Symbols.SymParam THEN Symbols.SetTypeId(i, tid) END;
          i := i + 1
        END
      END;
      IF errCount = 0 THEN
        IF IsOp(Tokens.ChSemi) THEN Advance END
      END
    END;
    IF errCount = 0 THEN Symbols.SetParamCount(curProc, cnt) END
  END ParseFormalParams;

  PROCEDURE AssignParamOffsets;
    VAR i, k, n: INTEGER;
  BEGIN
    n := Symbols.ParamCount(curProc);
    k := 0;
    i := 0;
    WHILE i < Symbols.Count() DO
      IF Symbols.Kind(i) = Symbols.SymParam THEN
        IF Symbols.Owner(i) = curProc THEN
          k := k + 1;
          Symbols.SetOffset(i, 2 + n - k)
        END
      END;
      i := i + 1
    END
  END AssignParamOffsets;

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

  PROCEDURE ParseIfTail(VAR outNode: INTEGER);
    VAR cond, thenHead, elseHead: INTEGER;
  BEGIN
    outNode := 0;
    IF errCount > 0 THEN RETURN END;
    IF IsKw(Tokens.KwElsif) THEN
      Advance;
      ParseExpr;
      cond := lastNode;
      ExpectKw(Tokens.KwThen, 201);
      ParseStmtSeq;
      thenHead := lastNode;
      ParseIfTail(elseHead);
      outNode := Ast.New(Ast.IfStmt, cond, thenHead, elseHead, 0, 0)
    ELSIF IsKw(Tokens.KwElse) THEN
      Advance;
      ParseStmtSeq;
      elseHead := lastNode;
      ExpectKw(Tokens.KwEnd, 202);
      outNode := elseHead
    ELSE
      ExpectKw(Tokens.KwEnd, 202)
    END
  END ParseIfTail;

  PROCEDURE ParseStatement;
    VAR s, l, node, cond, body, other, expr, args, sym, step: INTEGER;
        more: BOOLEAN;
  BEGIN
    lastNode := 0;
    IF errCount > 0 THEN RETURN END;
    IF IsKw(Tokens.KwIf) THEN
      Advance;
      ParseExpr;
      cond := lastNode;
      ExpectKw(Tokens.KwThen, 200);
      ParseStmtSeq;
      body := lastNode;
      ParseIfTail(other);
      lastNode := Ast.New(Ast.IfStmt, cond, body, other, 0, 0)
    ELSIF IsKw(Tokens.KwWhile) THEN
      Advance;
      ParseExpr;
      cond := lastNode;
      ExpectKw(Tokens.KwDo, 203);
      ParseStmtSeq;
      body := lastNode;
      ExpectKw(Tokens.KwEnd, 204);
      lastNode := Ast.New(Ast.WhileStmt, cond, body, 0, 0, 0)
    ELSIF IsKw(Tokens.KwRepeat) THEN
      Advance;
      ParseStmtSeq;
      body := lastNode;
      ExpectKw(Tokens.KwUntil, 205);
      ParseExpr;
      cond := lastNode;
      lastNode := Ast.New(Ast.RepeatStmt, body, cond, 0, 0, 0)
    ELSIF IsKw(Tokens.KwFor) THEN
      Advance;
      ExpectIdent(s, l, 206);
      sym := Symbols.Find(s, l);
      ExpectOp(Tokens.Assign, 207);
      ParseExpr;
      expr := lastNode;
      ExpectKw(Tokens.KwTo, 208);
      ParseExpr;
      other := lastNode;
      step := 0;
      IF errCount = 0 THEN
        IF IsKw(Tokens.KwBy) THEN
          Advance;
          ParseExpr;
          step := lastNode
        END
      END;
      ExpectKw(Tokens.KwDo, 209);
      ParseStmtSeq;
      body := lastNode;
      ExpectKw(Tokens.KwEnd, 210);
      lastNode := Ast.New(Ast.ForStmt, sym, expr, other, step, body)
    ELSIF IsKw(Tokens.KwLoop) THEN
      Advance;
      ParseStmtSeq;
      body := lastNode;
      ExpectKw(Tokens.KwEnd, 211);
      lastNode := Ast.New(Ast.LoopStmt, body, 0, 0, 0, 0)
    ELSIF IsKw(Tokens.KwExit) THEN
      Advance;
      lastNode := Ast.New(Ast.ExitStmt, 0, 0, 0, 0, 0)
    ELSIF IsKw(Tokens.KwReturn) THEN
      Advance;
      more := TRUE;
      IF IsTerminator() THEN more := FALSE END;
      IF IsOp(Tokens.ChSemi) THEN more := FALSE END;
      expr := 0;
      IF more THEN ParseExpr; expr := lastNode END;
      lastNode := Ast.New(Ast.ReturnStmt, expr, 0, 0, 0, 0)
    ELSE
      ParseDesignator;
      node := lastNode;
      IF errCount = 0 THEN
        IF IsOp(Tokens.Assign) THEN
          Advance;
          ParseExpr;
          lastNode := Ast.New(Ast.Assign, node, lastNode, 0, 0, 0)
        ELSIF IsOp(Tokens.ChLParen) THEN
          Advance;
          ParseActualList;
          args := lastNode;
          ExpectOp(Tokens.ChRParen, 212);
          node := Ast.New(Ast.Call, node, args, 0, 0, 0);
          lastNode := Ast.New(Ast.CallStmt, node, 0, 0, 0, 0)
        ELSE
          node := Ast.New(Ast.Call, node, 0, 0, 0, 0);
          lastNode := Ast.New(Ast.CallStmt, node, 0, 0, 0, 0)
        END
      END
    END
  END ParseStatement;

  PROCEDURE ParseStmtSeq;
    VAR head, tail, stmt, seq: INTEGER;
  BEGIN
    head := 0; tail := 0;
    LOOP
      IF errCount > 0 THEN EXIT END;
      IF IsTerminator() THEN EXIT END;
      ParseStatement;
      stmt := lastNode;
      IF errCount = 0 THEN
        IF stmt # 0 THEN
          seq := Ast.New(Ast.Seq, stmt, 0, 0, 0, 0);
          IF seq # 0 THEN
            IF head = 0 THEN head := seq
            ELSE Ast.SetB(tail, seq) END;
            tail := seq
          END
        END;
        IF IsOp(Tokens.ChSemi) THEN
          Advance
        ELSIF IsTerminator() THEN
          EXIT
        ELSE
          Fail(220)
        END
      END
    END;
    lastNode := head
  END ParseStmtSeq;

  PROCEDURE ParseProcDecl;
    VAR s, l, eS, eL, line, col, savedScope, savedOwner, savedProc: INTEGER;
        procSym, bodyNode, retType: INTEGER;
        forward: BOOLEAN;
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
    procSym := -1;
    IF errCount = 0 THEN
      IF IsOp(Tokens.ChStar) THEN Advance END;
      Symbols.Add(Symbols.SymProc, s, l, line, col);
      procSym := Symbols.LastIndex()
    END;
    savedScope := Symbols.Scope();
    savedOwner := curOwner;
    savedProc := curProc;
    Symbols.SetScope(savedScope + 1);
    IF errCount = 0 THEN
      curProc := procSym;
      curOwner := procSym;
      Symbols.SetOwnerScope(curOwner);
      IF IsOp(Tokens.ChLParen) THEN
        Advance;
        ParseFormalParams;
        IF errCount = 0 THEN AssignParamOffsets END
      END
    END;
    IF errCount = 0 THEN
      IF IsOp(Tokens.ChColon) THEN
        Advance;
        retType := ParseType();
        IF errCount = 0 THEN
          IF procSym >= 0 THEN Symbols.SetTypeId(procSym, retType) END
        END
      END
    END;
    ExpectOp(Tokens.ChSemi, 231);
    IF forward THEN
      curProc := savedProc;
      curOwner := savedOwner;
      Symbols.SetOwnerScope(curOwner);
      Symbols.SetScope(savedScope)
    ELSE
      ParseDecls;
      bodyNode := 0;
      IF errCount = 0 THEN
        IF IsKw(Tokens.KwBegin) THEN
          Advance;
          ParseStmtSeq;
          bodyNode := lastNode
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
      IF errCount = 0 THEN
        IF bodyNode = 0 THEN bodyNode := Ast.New(Ast.Seq, 0, 0, 0, 0, 0) END;
        IF procSym >= 0 THEN Symbols.SetRoot(procSym, bodyNode) END
      END;
      curProc := savedProc;
      curOwner := savedOwner;
      Symbols.SetOwnerScope(curOwner);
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
    lastNode := 0;
    bodyRoot := 0;
    Symbols.Reset;
    Ast.Reset;
    curOwner := 0;
    curProc := 0;
    Symbols.SetOwnerScope(curOwner);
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
        ParseStmtSeq;
        bodyRoot := lastNode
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

  PROCEDURE Body*(): INTEGER;
  BEGIN
    RETURN bodyRoot
  END Body;

END Parser.
