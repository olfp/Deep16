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

    TyNone* = 0;
    TyInt* = 1;
    TyBool* = 2;
    TyChar* = 3;
    TyByte* = 4;
    KindScalar* = 1;
    KindRecord* = 2;
    KindArray* = 3;
    KindPointer* = 4;
    MaxTypes = 64;
    MaxFields = 96;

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
    typeIds: ARRAY MaxSyms OF INTEGER;
    tKinds: ARRAY MaxTypes OF INTEGER;
    tSizes: ARRAY MaxTypes OF INTEGER;
    tElems: ARRAY MaxTypes OF INTEGER;
    tLens: ARRAY MaxTypes OF INTEGER;
    tHeads: ARRAY MaxTypes OF INTEGER;
    fStarts: ARRAY MaxFields OF INTEGER;
    fLens: ARRAY MaxFields OF INTEGER;
    fTypes: ARRAY MaxFields OF INTEGER;
    fOffsets: ARRAY MaxFields OF INTEGER;
    fNexts: ARRAY MaxFields OF INTEGER;
    count, currentScope, dataCells, ownerScope, typeCount, fieldCount: INTEGER;

  PROCEDURE SetRoot*(i, node: INTEGER);
  BEGIN roots[i] := node END SetRoot;

  PROCEDURE Root*(i: INTEGER): INTEGER;
  BEGIN RETURN roots[i] END Root;

  PROCEDURE SetParamCount*(i, n: INTEGER);
  BEGIN paramCounts[i] := n END SetParamCount;

  PROCEDURE ParamCount*(i: INTEGER): INTEGER;
  BEGIN RETURN paramCounts[i] END ParamCount;

  PROCEDURE SetLocalCount*(i, n: INTEGER);
  BEGIN localCounts[i] := n END SetLocalCount;

  PROCEDURE LocalCount*(i: INTEGER): INTEGER;
  BEGIN RETURN localCounts[i] END LocalCount;

  PROCEDURE SetVarPar*(i, v: INTEGER);
  BEGIN varPars[i] := v END SetVarPar;

  PROCEDURE VarPar*(i: INTEGER): INTEGER;
  BEGIN RETURN varPars[i] END VarPar;

  PROCEDURE SetOwnerScope*(o: INTEGER);
  BEGIN ownerScope := o END SetOwnerScope;

  PROCEDURE Owner*(i: INTEGER): INTEGER;
  BEGIN RETURN owners[i] END Owner;

  PROCEDURE SetTypeId*(i, t: INTEGER);
  BEGIN typeIds[i] := t END SetTypeId;

  PROCEDURE TypeId*(i: INTEGER): INTEGER;
  BEGIN RETURN typeIds[i] END TypeId;

  PROCEDURE NewType*(kind, size, elem, len: INTEGER): INTEGER;
  BEGIN
    IF typeCount + 1 < MaxTypes THEN
      typeCount := typeCount + 1;
      tKinds[typeCount] := kind;
      tSizes[typeCount] := size;
      tElems[typeCount] := elem;
      tLens[typeCount] := len;
      tHeads[typeCount] := -1;
      RETURN typeCount
    END;
    RETURN 0
  END NewType;

  PROCEDURE TypeKind*(t: INTEGER): INTEGER;
  BEGIN RETURN tKinds[t] END TypeKind;

  PROCEDURE TypeSize*(t: INTEGER): INTEGER;
  BEGIN
    IF t > 0 THEN RETURN tSizes[t] END;
    RETURN 0
  END TypeSize;

  PROCEDURE SetTypeSize*(t, size: INTEGER);
  BEGIN
    IF t > 0 THEN tSizes[t] := size END
  END SetTypeSize;

  PROCEDURE TypeElem*(t: INTEGER): INTEGER;
  BEGIN RETURN tElems[t] END TypeElem;

  PROCEDURE TypeLen*(t: INTEGER): INTEGER;
  BEGIN RETURN tLens[t] END TypeLen;

  PROCEDURE FieldCount*(): INTEGER;
  BEGIN RETURN fieldCount END FieldCount;

  PROCEDURE AddField*(rec, start, len: INTEGER);
    VAR f, g: INTEGER;
  BEGIN
    IF fieldCount < MaxFields THEN
      f := fieldCount;
      fieldCount := fieldCount + 1;
      fStarts[f] := start;
      fLens[f] := len;
      fTypes[f] := 0;
      fOffsets[f] := 0;
      fNexts[f] := -1;
      g := tHeads[rec];
      IF g < 0 THEN
        tHeads[rec] := f
      ELSE
        WHILE fNexts[g] >= 0 DO g := fNexts[g] END;
        fNexts[g] := f
      END
    END
  END AddField;

  PROCEDURE SetFieldType*(f, t: INTEGER);
  BEGIN fTypes[f] := t END SetFieldType;

  PROCEDURE FieldType*(f: INTEGER): INTEGER;
  BEGIN RETURN fTypes[f] END FieldType;

  PROCEDURE SetFieldOffset*(f, off: INTEGER);
  BEGIN fOffsets[f] := off END SetFieldOffset;

  PROCEDURE FieldOffset*(f: INTEGER): INTEGER;
  BEGIN RETURN fOffsets[f] END FieldOffset;

  PROCEDURE FindField*(rec, start, len: INTEGER): INTEGER;
    VAR f, j, ok: INTEGER;
  BEGIN
    IF rec <= 0 THEN RETURN -1 END;
    f := tHeads[rec];
    WHILE f >= 0 DO
      IF fLens[f] = len THEN
        ok := 1;
        j := 0;
        WHILE j < len DO
          IF ok = 1 THEN
            IF Source.CharAt(fStarts[f] + j) # Source.CharAt(start + j) THEN ok := 0 END
          END;
          j := j + 1
        END;
        IF ok = 1 THEN RETURN f END
      END;
      f := fNexts[f]
    END;
    RETURN -1
  END FindField;

  PROCEDURE Reset*;
  BEGIN
    count := 0;
    currentScope := 0;
    dataCells := 0;
    ownerScope := 0;
    typeCount := 4;
    fieldCount := 0;
    tKinds[1] := KindScalar; tSizes[1] := 1;
    tKinds[2] := KindScalar; tSizes[2] := 1;
    tKinds[3] := KindScalar; tSizes[3] := 1;
    tKinds[4] := KindScalar; tSizes[4] := 1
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
  BEGIN RETURN offsets[i] END Offset;

  PROCEDURE SetOffset*(i, off: INTEGER);
  BEGIN offsets[i] := off END SetOffset;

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
      typeIds[count] := 0;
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
  BEGIN RETURN kinds[i] END Kind;

  PROCEDURE Start*(i: INTEGER): INTEGER;
  BEGIN RETURN starts[i] END Start;

  PROCEDURE Len*(i: INTEGER): INTEGER;
  BEGIN RETURN lens[i] END Len;

  PROCEDURE Line*(i: INTEGER): INTEGER;
  BEGIN RETURN lines[i] END Line;

  PROCEDURE Col*(i: INTEGER): INTEGER;
  BEGIN RETURN cols[i] END Col;

  PROCEDURE ScopeOf*(i: INTEGER): INTEGER;
  BEGIN RETURN scopes[i] END ScopeOf;

END Symbols.
