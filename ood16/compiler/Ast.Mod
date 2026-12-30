MODULE Ast;
(* M4 AST/IR node store.  Nodes are integer indices into parallel arrays
   (kind, a, b, c, d, e); 0 is the null node.  The parser builds module-body
   expressions and statements here and the emitter walks them. *)

  CONST
    MaxNodes = 512;

    (* expressions *)
    IntLit* = 1;
    StringLit* = 2;
    Ident* = 3;
    Unary* = 4;
    Binary* = 5;
    Call* = 6;
    Field* = 7;
    Index* = 8;
    Deref* = 9;
    Arg* = 10;

    (* statement/sequence nodes *)
    Seq* = 11;
    Assign* = 12;
    CallStmt* = 13;
    IfStmt* = 14;
    WhileStmt* = 15;
    RepeatStmt* = 16;
    ForStmt* = 17;
    LoopStmt* = 18;
    ExitStmt* = 19;
    ReturnStmt* = 20;

  VAR
    kinds: ARRAY MaxNodes + 1 OF INTEGER;
    as: ARRAY MaxNodes + 1 OF INTEGER;
    bs: ARRAY MaxNodes + 1 OF INTEGER;
    cs: ARRAY MaxNodes + 1 OF INTEGER;
    ds: ARRAY MaxNodes + 1 OF INTEGER;
    es: ARRAY MaxNodes + 1 OF INTEGER;
    count: INTEGER;

  PROCEDURE Reset*;
  BEGIN
    count := 0
  END Reset;

  PROCEDURE Count*(): INTEGER;
  BEGIN
    RETURN count
  END Count;

  PROCEDURE Full*(): BOOLEAN;
  BEGIN
    RETURN count >= MaxNodes
  END Full;

  PROCEDURE New*(kind, a, b, c, d, e: INTEGER): INTEGER;
  BEGIN
    IF count >= MaxNodes THEN RETURN 0 END;
    count := count + 1;
    kinds[count] := kind;
    as[count] := a;
    bs[count] := b;
    cs[count] := c;
    ds[count] := d;
    es[count] := e;
    RETURN count
  END New;

  PROCEDURE Kind*(n: INTEGER): INTEGER;
  BEGIN
    IF n > 0 THEN
      IF n <= count THEN RETURN kinds[n] END
    END;
    RETURN 0
  END Kind;

  PROCEDURE A*(n: INTEGER): INTEGER;
  BEGIN
    IF n > 0 THEN
      IF n <= count THEN RETURN as[n] END
    END;
    RETURN 0
  END A;

  PROCEDURE B*(n: INTEGER): INTEGER;
  BEGIN
    IF n > 0 THEN
      IF n <= count THEN RETURN bs[n] END
    END;
    RETURN 0
  END B;

  PROCEDURE C*(n: INTEGER): INTEGER;
  BEGIN
    IF n > 0 THEN
      IF n <= count THEN RETURN cs[n] END
    END;
    RETURN 0
  END C;

  PROCEDURE D*(n: INTEGER): INTEGER;
  BEGIN
    IF n > 0 THEN
      IF n <= count THEN RETURN ds[n] END
    END;
    RETURN 0
  END D;

  PROCEDURE E*(n: INTEGER): INTEGER;
  BEGIN
    IF n > 0 THEN
      IF n <= count THEN RETURN es[n] END
    END;
    RETURN 0
  END E;

  PROCEDURE SetB*(n, v: INTEGER);
  BEGIN
    IF n > 0 THEN
      IF n <= count THEN bs[n] := v END
    END
  END SetB;

END Ast.
