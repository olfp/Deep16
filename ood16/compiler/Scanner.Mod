MODULE Scanner;
(* M4 lexer for the Oberon-2 source surface.  It reads Source.CharAt and fills
   a Tokens.Token; the parser consumes tokens through Next. *)

  IMPORT Tokens, Source;

  VAR
    pos, line, col: INTEGER;
    curKind, curId, curStart, curLen, curLine, curCol: INTEGER;

  PROCEDURE IsLetter(c: CHAR): BOOLEAN;
  BEGIN
    IF c >= "A" THEN
      IF c <= "Z" THEN RETURN TRUE END
    END;
    IF c >= "a" THEN
      IF c <= "z" THEN RETURN TRUE END
    END;
    RETURN FALSE
  END IsLetter;

  PROCEDURE IsDigit(c: CHAR): BOOLEAN;
  BEGIN
    IF c >= "0" THEN
      IF c <= "9" THEN RETURN TRUE END
    END;
    RETURN FALSE
  END IsDigit;

  PROCEDURE IsIdentChar(c: CHAR): BOOLEAN;
  BEGIN
    IF IsLetter(c) THEN RETURN TRUE END;
    IF IsDigit(c) THEN RETURN TRUE END;
    IF c = "_" THEN RETURN TRUE END;
    RETURN FALSE
  END IsIdentChar;

  PROCEDURE Advance;
    VAR c: CHAR;
  BEGIN
    IF pos < Source.Length() THEN
      c := Source.CharAt(pos);
      pos := pos + 1;
      IF c = CHR(10) THEN
        line := line + 1;
        col := 1
      ELSE
        col := col + 1
      END
    END
  END Advance;

  PROCEDURE PeekNext(c: CHAR): BOOLEAN;
  BEGIN
    IF pos + 1 < Source.Length() THEN
      IF Source.CharAt(pos + 1) = c THEN RETURN TRUE END
    END;
    RETURN FALSE
  END PeekNext;

  PROCEDURE SkipComment;
    VAR depth: INTEGER; c: CHAR;
  BEGIN
    Advance; Advance;
    depth := 1;
    WHILE depth > 0 DO
      IF pos >= Source.Length() THEN
        depth := 0
      ELSE
        c := Source.CharAt(pos);
        IF c = "(" THEN
          IF PeekNext("*") THEN
            Advance; Advance; depth := depth + 1
          ELSE
            Advance
          END
        ELSIF c = "*" THEN
          IF PeekNext(")") THEN
            Advance; Advance; depth := depth - 1
          ELSE
            Advance
          END
        ELSE
          Advance
        END
      END
    END
  END SkipComment;

  PROCEDURE SkipTrivia;
    VAR c: CHAR; cont: BOOLEAN;
  BEGIN
    cont := TRUE;
    WHILE cont DO
      IF pos >= Source.Length() THEN
        cont := FALSE
      ELSE
        c := Source.CharAt(pos);
        IF c = " " THEN Advance
        ELSIF c = CHR(9) THEN Advance
        ELSIF c = CHR(10) THEN Advance
        ELSIF c = CHR(13) THEN Advance
        ELSIF c = "(" THEN
          IF PeekNext("*") THEN SkipComment ELSE cont := FALSE END
        ELSE
          cont := FALSE
        END
      END
    END
  END SkipTrivia;

  PROCEDURE MatchKw(start, len: INTEGER; kw: ARRAY OF CHAR): BOOLEAN;
    VAR i, ok: INTEGER;
  BEGIN
    ok := 1;
    FOR i := 0 TO len - 1 DO
      IF ok = 1 THEN
        IF kw[i] = 0X THEN
          ok := 0
        ELSIF kw[i] # Source.CharAt(start + i) THEN
          ok := 0
        END
      END
    END;
    IF ok = 1 THEN
      IF kw[len] # 0X THEN ok := 0 END
    END;
    RETURN ok = 1
  END MatchKw;

  PROCEDURE KeywordId(start, len: INTEGER): INTEGER;
  BEGIN
    IF MatchKw(start, len, "ARRAY") THEN RETURN Tokens.KwArray END;
    IF MatchKw(start, len, "BEGIN") THEN RETURN Tokens.KwBegin END;
    IF MatchKw(start, len, "BY") THEN RETURN Tokens.KwBy END;
    IF MatchKw(start, len, "CASE") THEN RETURN Tokens.KwCase END;
    IF MatchKw(start, len, "CONST") THEN RETURN Tokens.KwConst END;
    IF MatchKw(start, len, "DIV") THEN RETURN Tokens.KwDiv END;
    IF MatchKw(start, len, "DO") THEN RETURN Tokens.KwDo END;
    IF MatchKw(start, len, "ELSE") THEN RETURN Tokens.KwElse END;
    IF MatchKw(start, len, "ELSIF") THEN RETURN Tokens.KwElsif END;
    IF MatchKw(start, len, "END") THEN RETURN Tokens.KwEnd END;
    IF MatchKw(start, len, "EXIT") THEN RETURN Tokens.KwExit END;
    IF MatchKw(start, len, "FALSE") THEN RETURN Tokens.KwFalse END;
    IF MatchKw(start, len, "FOR") THEN RETURN Tokens.KwFor END;
    IF MatchKw(start, len, "IF") THEN RETURN Tokens.KwIf END;
    IF MatchKw(start, len, "IMPORT") THEN RETURN Tokens.KwImport END;
    IF MatchKw(start, len, "IN") THEN RETURN Tokens.KwIn END;
    IF MatchKw(start, len, "IS") THEN RETURN Tokens.KwIs END;
    IF MatchKw(start, len, "LOOP") THEN RETURN Tokens.KwLoop END;
    IF MatchKw(start, len, "MOD") THEN RETURN Tokens.KwMod END;
    IF MatchKw(start, len, "MODULE") THEN RETURN Tokens.KwModule END;
    IF MatchKw(start, len, "NIL") THEN RETURN Tokens.KwNil END;
    IF MatchKw(start, len, "OF") THEN RETURN Tokens.KwOf END;
    IF MatchKw(start, len, "OR") THEN RETURN Tokens.KwOr END;
    IF MatchKw(start, len, "POINTER") THEN RETURN Tokens.KwPointer END;
    IF MatchKw(start, len, "PROCEDURE") THEN RETURN Tokens.KwProcedure END;
    IF MatchKw(start, len, "RECORD") THEN RETURN Tokens.KwRecord END;
    IF MatchKw(start, len, "REPEAT") THEN RETURN Tokens.KwRepeat END;
    IF MatchKw(start, len, "RETURN") THEN RETURN Tokens.KwReturn END;
    IF MatchKw(start, len, "THEN") THEN RETURN Tokens.KwThen END;
    IF MatchKw(start, len, "TO") THEN RETURN Tokens.KwTo END;
    IF MatchKw(start, len, "TRUE") THEN RETURN Tokens.KwTrue END;
    IF MatchKw(start, len, "TYPE") THEN RETURN Tokens.KwType END;
    IF MatchKw(start, len, "UNTIL") THEN RETURN Tokens.KwUntil END;
    IF MatchKw(start, len, "VAR") THEN RETURN Tokens.KwVar END;
    IF MatchKw(start, len, "WHILE") THEN RETURN Tokens.KwWhile END;
    IF MatchKw(start, len, "AND") THEN RETURN Tokens.KwAnd END;
    IF MatchKw(start, len, "NOT") THEN RETURN Tokens.KwNot END;
    RETURN 0
  END KeywordId;

  PROCEDURE Init*;
  BEGIN
    pos := 0;
    line := 1;
    col := 1;
    curKind := Tokens.Eof;
    curId := 0;
    curStart := 0;
    curLen := 0;
    curLine := 1;
    curCol := 1
  END Init;

  PROCEDURE Next*(VAR t: Tokens.Token);
    VAR c, n: CHAR; cont: BOOLEAN; kw: INTEGER;
  BEGIN
    SkipTrivia;
    curStart := pos;
    curLine := line;
    curCol := col;
    curLen := 0;
    curId := 0;
    IF pos >= Source.Length() THEN
      curKind := Tokens.Eof
    ELSE
      c := Source.CharAt(pos);
      IF IsLetter(c) THEN
        Advance;
        cont := TRUE;
        WHILE cont DO
          IF pos >= Source.Length() THEN
            cont := FALSE
          ELSE
            n := Source.CharAt(pos);
            IF IsIdentChar(n) THEN Advance ELSE cont := FALSE END
          END
        END;
        curLen := pos - curStart;
        kw := KeywordId(curStart, curLen);
        IF kw > 0 THEN
          curKind := Tokens.Keyword;
          curId := kw
        ELSE
          curKind := Tokens.Ident;
          curId := 0
        END
      ELSIF IsDigit(c) THEN
        Advance;
        cont := TRUE;
        WHILE cont DO
          IF pos >= Source.Length() THEN
            cont := FALSE
          ELSE
            n := Source.CharAt(pos);
            IF IsIdentChar(n) THEN Advance ELSE cont := FALSE END
          END
        END;
        curLen := pos - curStart;
        n := Source.CharAt(pos - 1);
        IF n = "X" THEN
          curKind := Tokens.CharLit
        ELSIF n = "x" THEN
          curKind := Tokens.CharLit
        ELSE
          curKind := Tokens.Number
        END
      ELSIF c = 22X THEN
        Advance;
        cont := TRUE;
        WHILE cont DO
          IF pos >= Source.Length() THEN
            cont := FALSE
          ELSE
            n := Source.CharAt(pos);
            IF n = 22X THEN
              Advance;
              cont := FALSE
            ELSE
              Advance
            END
          END
        END;
        curLen := pos - curStart;
        curKind := Tokens.String
      ELSE
        curLen := 1;
        curKind := Tokens.Punct;
        Advance;
        IF c = ":" THEN
          IF pos < Source.Length() THEN
            n := Source.CharAt(pos);
            IF n = "=" THEN
              Advance;
              curLen := 2;
              curKind := Tokens.Operator;
              curId := Tokens.Assign
            ELSE
              curId := Tokens.ChColon
            END
          ELSE
            curId := Tokens.ChColon
          END
        ELSIF c = "<" THEN
          curKind := Tokens.Operator;
          curId := Tokens.ChLt;
          IF pos < Source.Length() THEN
            n := Source.CharAt(pos);
            IF n = "=" THEN
              Advance;
              curLen := 2;
              curId := Tokens.LE
            END
          END
        ELSIF c = ">" THEN
          curKind := Tokens.Operator;
          curId := Tokens.ChGt;
          IF pos < Source.Length() THEN
            n := Source.CharAt(pos);
            IF n = "=" THEN
              Advance;
              curLen := 2;
              curId := Tokens.GE
            END
          END
        ELSIF c = "+" THEN
          curKind := Tokens.Operator;
          curId := Tokens.ChPlus
        ELSIF c = "-" THEN
          curKind := Tokens.Operator;
          curId := Tokens.ChMinus
        ELSIF c = "*" THEN
          curKind := Tokens.Operator;
          curId := Tokens.ChStar
        ELSIF c = "/" THEN
          curKind := Tokens.Operator;
          curId := Tokens.ChSlash
        ELSIF c = "=" THEN
          curKind := Tokens.Operator;
          curId := Tokens.ChEq
        ELSIF c = "#" THEN
          curKind := Tokens.Operator;
          curId := Tokens.ChNe
        ELSIF c = "." THEN
          curId := Tokens.ChDot;
          IF pos < Source.Length() THEN
            n := Source.CharAt(pos);
            IF n = "." THEN
              Advance;
              curLen := 2;
              curId := Tokens.Range
            END
          END
        ELSIF c = "," THEN
          curId := Tokens.ChComma
        ELSIF c = ";" THEN
          curId := Tokens.ChSemi
        ELSIF c = "(" THEN
          curId := Tokens.ChLParen
        ELSIF c = ")" THEN
          curId := Tokens.ChRParen
        ELSIF c = "[" THEN
          curId := Tokens.ChLBrack
        ELSIF c = "]" THEN
          curId := Tokens.ChRBrack
        ELSIF c = "^" THEN
          curId := Tokens.ChDeref
        ELSIF c = "~" THEN
          curKind := Tokens.Operator;
          curId := Tokens.ChTilde
        ELSIF c = "&" THEN
          curKind := Tokens.Operator;
          curId := Tokens.ChAmp
        ELSIF c = "|" THEN
          curId := Tokens.ChBar
        ELSE
          curKind := Tokens.Error;
          curId := 0
        END
      END
    END;
    t.kind := curKind;
    t.id := curId;
    t.start := curStart;
    t.len := curLen;
    t.line := curLine;
    t.col := curCol
  END Next;

END Scanner.
