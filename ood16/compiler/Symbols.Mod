MODULE Symbols;
(* M4 symbol table.  Names stay as offsets into Source.buf so the table costs
   no character storage; scopes are numbered by the parser (module = 0,
   procedure parameters/locals = one deeper). *)

  IMPORT Source;

  CONST
    MaxSyms = 256;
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
    offsets: ARRAY MaxSyms OF INTEGER;
    roots: ARRAY MaxSyms OF INTEGER;
    paramCounts: ARRAY MaxSyms OF INTEGER;
    localCounts: ARRAY MaxSyms OF INTEGER;
    varPars: ARRAY MaxSyms OF INTEGER;
    owners: ARRAY MaxSyms OF INTEGER;
    count, currentScope, dataCells, ownerScope: INTEGER;

  PROCEDURE SetRoot*(i, node: INTEGER);
  BEGIN
    IF i >= 0 THEN IF i < count THEN roots[i] := node END END
  END SetRoot;

  PROCEDURE Root*(i: INTEGER): INTEGER;
  BEGIN
    IF i >= 0 THEN IF i < count THEN RETURN roots[i] END END;
    RETURN 0
  END Root;

  PROCEDURE SetParamCount*(i, n: INTEGER);
  BEGIN
    IF i >= 0 THEN IF i < count THEN paramCounts[i] := n END END
  END SetParamCount;

  PROCEDURE ParamCount*(i: INTEGER): INTEGER;
  BEGIN
    IF i >= 0 THEN IF i < count THEN RETURN paramCounts[i] END END;
    RETURN 0
  END ParamCount;

  PROCEDURE SetLocalCount*(i, n: INTEGER);
  BEGIN
    IF i >= 0 THEN IF i < count THEN localCounts[i] := n END END
  END SetLocalCount;

  PROCEDURE LocalCount*(i: INTEGER): INTEGER;
  BEGIN
    IF i >= 0 THEN IF i < count THEN RETURN localCounts[i] END END;
    RETURN 0
  END LocalCount;

  PROCEDURE SetVarPar*(i, v: INTEGER);
  BEGIN
    IF i >= 0 THEN IF i < count THEN varPars[i] := v END END
  END SetVarPar;

  PROCEDURE VarPar*(i: INTEGER): INTEGER;
  BEGIN
    IF i >= 0 THEN IF i < count THEN RETURN varPars[i] END END;
    RETURN 0
  END VarPar;

  PROCEDURE SetOwnerScope*(o: INTEGER);
  BEGIN
    ownerScope := o
  END SetOwnerScope;

  PROCEDURE Owner*(i: INTEGER): INTEGER;
  BEGIN
    IF i >= 0 THEN
      IF i < count THEN RETURN owners[i] END
    END;
    RETURN 0
  END Owner;

  PROCEDURE Reset*;
  BEGIN
    count := 0;
    currentScope := 0;
    dataCells := 0;
    ownerScope := 0
  END Reset;

  PROCEDURE DataCells*(): INTEGER;
  BEGIN
    RETURN dataCells
  END DataCells;

  PROCEDURE SetDataCells*(n: INTEGER);
  BEGIN
    dataCells := n
  END SetDataCells;

  PROCEDURE LastIndex*(): INTEGER;
  BEGIN
    RETURN count - 1
  END LastIndex;

  PROCEDURE Offset*(i: INTEGER): INTEGER;
  BEGIN
    IF i >= 0 THEN
      IF i < count THEN RETURN offsets[i] END
    END;
    RETURN 0
  END Offset;

  PROCEDURE SetOffset*(i, off: INTEGER);
  BEGIN
    IF i >= 0 THEN
      IF i < count THEN offsets[i] := off END
    END
  END SetOffset;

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
      offsets[count] := 0;
      roots[count] := 0;
      paramCounts[count] := 0;
      localCounts[count] := 0;
      varPars[count] := 0;
      owners[count] := ownerScope;
      count := count + 1
    END
  END Add;

  PROCEDURE Find*(start, len: INTEGER): INTEGER;
    VAR i, j, ok: INTEGER;
  BEGIN
    i := count - 1;
    WHILE i >= 0 DO
      IF lens[i] = len THEN
        ok := 1;
        IF owners[i] # ownerScope THEN
          IF owners[i] # 0 THEN ok := 0 END
        END;
        j := 0;
        WHILE j < len DO
          IF ok = 1 THEN
            IF starts[i] + j >= 0 THEN
              IF Source.CharAt(starts[i] + j) # Source.CharAt(start + j) THEN ok := 0 END
            END
          END;
          j := j + 1
        END;
        IF ok = 1 THEN RETURN i END
      END;
      i := i - 1
    END;
    RETURN -1
  END Find;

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
