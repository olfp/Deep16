MODULE HeapOom;
(* A request larger than the whole heap cannot be satisfied even after the
   automatic collection retry, so Heap.Alloc must still report HEAP!. *)
  IMPORT Heap;
  VAR p: INTEGER;
BEGIN
  p := Heap.Alloc(30000)
END HeapOom.
