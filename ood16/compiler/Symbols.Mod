MODULE Symbols;
(* M4 symbol table.  Names stay as offsets into Source.buf so the table costs
   no character storage; scopes are numbered by the parser (module = 0,
   procedure parameters/locals = one deeper). *)

  CONST
    MaxSyms = 512;
    SymModule* = 1;
    SymImport* = 2;
    SymType* = 3;
    SymVar* = 4;
    SymProc* = 5;
    SymParam* = 6;
    SymConst* = 7;

  VAR
    kinds: ARRAY MaxSyms OF INTEGER;
    starts: ARRAY MaxSyms OF INTEGER;
    lens: ARRAY MaxSyms OF INTEGER;
    lines: ARRAY MaxSyms OF INTEGER;
    cols: ARRAY MaxSyms OF INTEGER;
    scopes: ARRAY MaxSyms OF INTEGER;
    count, currentScope: INTEGER;

  PROCEDURE Reset*;
  BEGIN
    count := 0;
    currentScope := 0
  END Reset;

  PROCEDURE SetScope*(s: INTEGER);
  BEGIN
    currentScope := s
  END SetScope;

  PROCEDURE Scope*(): INTEGER;
  BEGIN
    RETURN currentScope
  END Scope;

  PROCEDURE Count*(): INTEGER;
  BEGIN
    RETURN count
  END Count;

  PROCEDURE Add*(kind, start, len, line, col: INTEGER);
  BEGIN
    IF count < MaxSyms THEN
      kinds[count] := kind;
      starts[count] := start;
      lens[count] := len;
      lines[count] := line;
      cols[count] := col;
      scopes[count] := currentScope;
      count := count + 1
    END
  END Add;

  PROCEDURE Kind*(i: INTEGER): INTEGER;
  BEGIN
    IF i >= 0 THEN
      IF i < count THEN RETURN kinds[i] END
    END;
    RETURN 0
  END Kind;

  PROCEDURE Start*(i: INTEGER): INTEGER;
  BEGIN
    IF i >= 0 THEN
      IF i < count THEN RETURN starts[i] END
    END;
    RETURN 0
  END Start;

  PROCEDURE Len*(i: INTEGER): INTEGER;
  BEGIN
    IF i >= 0 THEN
      IF i < count THEN RETURN lens[i] END
    END;
    RETURN 0
  END Len;

  PROCEDURE Line*(i: INTEGER): INTEGER;
  BEGIN
    IF i >= 0 THEN
      IF i < count THEN RETURN lines[i] END
    END;
    RETURN 0
  END Line;

  PROCEDURE Col*(i: INTEGER): INTEGER;
  BEGIN
    IF i >= 0 THEN
      IF i < count THEN RETURN cols[i] END
    END;
    RETURN 0
  END Col;

  PROCEDURE ScopeOf*(i: INTEGER): INTEGER;
  BEGIN
    IF i >= 0 THEN
      IF i < count THEN RETURN scopes[i] END
    END;
    RETURN 0
  END ScopeOf;

END Symbols.
