MODULE Scanner;
(* M4 lexer for the Oberon-2 source surface.  It reads Source.CharAt and fills
   a Tokens.Token; the parser consumes tokens through Next. *)

  IMPORT Tokens, Source;

  VAR
    pos, line, col: INTEGER;
    curKind, curStart, curLen, curLine, curCol: INTEGER;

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

  PROCEDURE IsKeyword(start, len: INTEGER): BOOLEAN;
  BEGIN
    IF MatchKw(start, len, "ARRAY") THEN RETURN TRUE END;
    IF MatchKw(start, len, "BEGIN") THEN RETURN TRUE END;
    IF MatchKw(start, len, "BY") THEN RETURN TRUE END;
    IF MatchKw(start, len, "CASE") THEN RETURN TRUE END;
    IF MatchKw(start, len, "CONST") THEN RETURN TRUE END;
    IF MatchKw(start, len, "DIV") THEN RETURN TRUE END;
    IF MatchKw(start, len, "DO") THEN RETURN TRUE END;
    IF MatchKw(start, len, "ELSE") THEN RETURN TRUE END;
    IF MatchKw(start, len, "ELSIF") THEN RETURN TRUE END;
    IF MatchKw(start, len, "END") THEN RETURN TRUE END;
    IF MatchKw(start, len, "EXIT") THEN RETURN TRUE END;
    IF MatchKw(start, len, "FALSE") THEN RETURN TRUE END;
    IF MatchKw(start, len, "FOR") THEN RETURN TRUE END;
    IF MatchKw(start, len, "IF") THEN RETURN TRUE END;
    IF MatchKw(start, len, "IMPORT") THEN RETURN TRUE END;
    IF MatchKw(start, len, "IN") THEN RETURN TRUE END;
    IF MatchKw(start, len, "IS") THEN RETURN TRUE END;
    IF MatchKw(start, len, "LOOP") THEN RETURN TRUE END;
    IF MatchKw(start, len, "MOD") THEN RETURN TRUE END;
    IF MatchKw(start, len, "MODULE") THEN RETURN TRUE END;
    IF MatchKw(start, len, "NIL") THEN RETURN TRUE END;
    IF MatchKw(start, len, "OF") THEN RETURN TRUE END;
    IF MatchKw(start, len, "OR") THEN RETURN TRUE END;
    IF MatchKw(start, len, "POINTER") THEN RETURN TRUE END;
    IF MatchKw(start, len, "PROCEDURE") THEN RETURN TRUE END;
    IF MatchKw(start, len, "RECORD") THEN RETURN TRUE END;
    IF MatchKw(start, len, "REPEAT") THEN RETURN TRUE END;
    IF MatchKw(start, len, "RETURN") THEN RETURN TRUE END;
    IF MatchKw(start, len, "THEN") THEN RETURN TRUE END;
    IF MatchKw(start, len, "TO") THEN RETURN TRUE END;
    IF MatchKw(start, len, "TRUE") THEN RETURN TRUE END;
    IF MatchKw(start, len, "TYPE") THEN RETURN TRUE END;
    IF MatchKw(start, len, "UNTIL") THEN RETURN TRUE END;
    IF MatchKw(start, len, "VAR") THEN RETURN TRUE END;
    IF MatchKw(start, len, "WHILE") THEN RETURN TRUE END;
    IF MatchKw(start, len, "AND") THEN RETURN TRUE END;
    IF MatchKw(start, len, "NOT") THEN RETURN TRUE END;
    RETURN FALSE
  END IsKeyword;

  PROCEDURE Init*;
  BEGIN
    pos := 0;
    line := 1;
    col := 1;
    curKind := Tokens.Eof;
    curStart := 0;
    curLen := 0;
    curLine := 1;
    curCol := 1
  END Init;

  PROCEDURE Next*(VAR t: Tokens.Token);
    VAR c, n: CHAR; cont: BOOLEAN;
  BEGIN
    SkipTrivia;
    curStart := pos;
    curLine := line;
    curCol := col;
    curLen := 0;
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
        IF IsKeyword(curStart, curLen) THEN
          curKind := Tokens.Keyword
        ELSE
          curKind := Tokens.Ident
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
      ELSIF c = '"' THEN
        Advance;
        cont := TRUE;
        WHILE cont DO
          IF pos >= Source.Length() THEN
            cont := FALSE
          ELSE
            n := Source.CharAt(pos);
            IF n = '"' THEN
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
        Advance;
        IF c = ":" THEN
          IF pos < Source.Length() THEN
            n := Source.CharAt(pos);
            IF n = "=" THEN
              Advance;
              curLen := 2;
              curKind := Tokens.Operator
            ELSE
              curKind := Tokens.Punct
            END
          ELSE
            curKind := Tokens.Punct
          END
        ELSIF c = "<" THEN
          curKind := Tokens.Operator;
          IF pos < Source.Length() THEN
            n := Source.CharAt(pos);
            IF n = "=" THEN Advance; curLen := 2 END
          END
        ELSIF c = ">" THEN
          curKind := Tokens.Operator;
          IF pos < Source.Length() THEN
            n := Source.CharAt(pos);
            IF n = "=" THEN Advance; curLen := 2 END
          END
        ELSIF c = "+" THEN
          curKind := Tokens.Operator
        ELSIF c = "-" THEN
          curKind := Tokens.Operator
        ELSIF c = "*" THEN
          curKind := Tokens.Operator
        ELSIF c = "/" THEN
          curKind := Tokens.Operator
        ELSIF c = "=" THEN
          curKind := Tokens.Operator
        ELSIF c = "#" THEN
          curKind := Tokens.Operator
        ELSIF c = "." THEN
          curKind := Tokens.Punct;
          IF pos < Source.Length() THEN
            n := Source.CharAt(pos);
            IF n = "." THEN Advance; curLen := 2 END
          END
        ELSIF c = "," THEN
          curKind := Tokens.Punct
        ELSIF c = ";" THEN
          curKind := Tokens.Punct
        ELSIF c = "(" THEN
          curKind := Tokens.Punct
        ELSIF c = ")" THEN
          curKind := Tokens.Punct
        ELSIF c = "[" THEN
          curKind := Tokens.Punct
        ELSIF c = "]" THEN
          curKind := Tokens.Punct
        ELSIF c = "{" THEN
          curKind := Tokens.Punct
        ELSIF c = "}" THEN
          curKind := Tokens.Punct
        ELSIF c = "^" THEN
          curKind := Tokens.Punct
        ELSIF c = "|" THEN
          curKind := Tokens.Punct
        ELSE
          curKind := Tokens.Error
        END
      END
    END;
    t.kind := curKind;
    t.start := curStart;
    t.len := curLen;
    t.line := curLine;
    t.col := curCol
  END Next;

END Scanner.
