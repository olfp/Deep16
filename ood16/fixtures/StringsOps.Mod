MODULE StringsOps;
(* Strings: Length, Pos, Extract, Append, Insert, Delete and Cap. *)
  IMPORT SYSTEM, Strings, Out;
  VAR a, b, c: ARRAY 32 OF CHAR;
      len, pos, miss, ap, ex, ins, del, capOk, ok: INTEGER;
BEGIN
  a[0] := "H"; a[1] := "E"; a[2] := "L"; a[3] := "L"; a[4] := "O"; a[5] := 0X;
  b[0] := "L"; b[1] := "O"; b[2] := 0X;

  len := Strings.Length(SYSTEM.ADR(a));
  pos := Strings.Pos(SYSTEM.ADR(b), SYSTEM.ADR(a));

  Strings.Extract(SYSTEM.ADR(a), 1, 3, SYSTEM.ADR(c));
  ex := Strings.Length(SYSTEM.ADR(c));

  Strings.Append(SYSTEM.ADR(b), SYSTEM.ADR(c));
  ap := Strings.Length(SYSTEM.ADR(c));

  Strings.Insert(SYSTEM.ADR(b), 1, SYSTEM.ADR(c));
  ins := Strings.Length(SYSTEM.ADR(c));

  Strings.Delete(SYSTEM.ADR(c), 1, 2);
  del := Strings.Length(SYSTEM.ADR(c));

  b[0] := "X"; b[1] := "Y"; b[2] := 0X;
  miss := Strings.Pos(SYSTEM.ADR(b), SYSTEM.ADR(a));

  c[0] := "a"; c[1] := "b"; c[2] := "z"; c[3] := 0X;
  Strings.Cap(SYSTEM.ADR(c));
  capOk := 0;
  IF c[0] = "A" THEN
    IF c[1] = "B" THEN
      IF c[2] = "Z" THEN capOk := 1 END
    END
  END;

  ok := 1;
  IF len # 5 THEN ok := 0 END;
  IF pos # 3 THEN ok := 0 END;
  IF ex # 3 THEN ok := 0 END;
  IF ap # 5 THEN ok := 0 END;
  IF ins # 7 THEN ok := 0 END;
  IF del # 5 THEN ok := 0 END;
  IF miss # -1 THEN ok := 0 END;
  IF capOk # 1 THEN ok := 0 END;

  Out.String("strings len="); Out.Int(len, 0);
  Out.String(" pos="); Out.Int(pos, 0);
  Out.String(" extract="); Out.Int(ex, 0);
  Out.String(" append="); Out.Int(ap, 0);
  Out.String(" insert="); Out.Int(ins, 0);
  Out.String(" delete="); Out.Int(del, 0);
  Out.String(" miss="); Out.Int(miss, 0);
  Out.String(" cap="); Out.Int(capOk, 0);
  Out.String(" ok="); Out.Int(ok, 0);
  Out.Ln
END StringsOps.
