MODULE GcStale;
  IMPORT Gc;
  TYPE Node = POINTER TO RECORD v, w: INTEGER END;
  VAR m, nilAtEntry: INTEGER;
  PROCEDURE Deep(flag: INTEGER): INTEGER;
    VAR p: Node;             (* assigned only when flag = 1 *)
  BEGIN
    IF flag = 1 THEN
      NEW(p); p.v := 1; p.w := 2;
      RETURN 0
    END;
    IF p = NIL THEN nilAtEntry := 1 END;   (* the cell was zeroed at entry *)
    Gc.Collect;
    RETURN Gc.Marked()
  END Deep;
BEGIN
  m := Deep(1) + Deep(0)     (* same frame cells, second call assigns nothing *)
END GcStale.
