MODULE DescMap;
  TYPE Node = POINTER TO RECORD next: Node; tag: INTEGER END;
  VAR p: Node;
BEGIN
  NEW(p)
END DescMap.
