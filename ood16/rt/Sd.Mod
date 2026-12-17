MODULE Sd;
(* FAT root directory over BDOS functions 30..41: the SD-card FAT32 volume
   (DeviceSd = 0) and the internal config-flash FAT12 superfloppy
   (DeviceIf = 1).

   Names are NUL-terminated strings (an ARRAY OF CHAR or a string literal);
   buffers are DS offsets of one-cell-per-byte arrays, like the BDOS FAT
   interface. Open modes are 0 (read) and 1 (write/create/truncate). Find
   returns 0 for an entry, 1 at the end of the root directory, and -1 on
   error; Read/Write return the byte count or -1; other calls return 0 or -1
   with the FAT error code through err (or through Entry/Find's err). *)

  IMPORT Bdos, SYSTEM;

  CONST
    OpenRead* = 0;
    OpenWrite* = 1;

    DeviceSd* = 0;          (* external SD card, FAT32 *)
    DeviceIf* = 1;          (* internal config-flash FAT12 *)

    ErrNoCard* = 1;
    ErrMount* = 2;
    ErrLayout* = 3;
    ErrName* = 4;
    ErrNotFound* = 5;
    ErrState* = 6;
    ErrFull* = 7;
    ErrIO* = 8;
    ErrWriteProtect* = 9;
    ErrExists* = 10;

  TYPE
    Entry* = RECORD
      name*: ARRAY 11 OF CHAR;
      attr*, clusLo*, clusHi*, sizeLo*, sizeHi*: INTEGER
    END;

    Req = RECORD a, b, c: INTEGER END;
    FindReq = RECORD name, out: INTEGER END;

  VAR
    copyBuf: ARRAY 512 OF INTEGER;

  PROCEDURE Init*(VAR err: INTEGER): INTEGER;
  BEGIN
    RETURN Bdos.Call(30, 0, err)
  END Init;

  (* BDOS 41: -1 queries the selected FAT device, otherwise selects it. *)
  PROCEDURE Device*(VAR err: INTEGER): INTEGER;
  BEGIN
    RETURN Bdos.Call(41, -1, err)
  END Device;

  PROCEDURE SetDevice*(dev: INTEGER; VAR err: INTEGER): INTEGER;
  BEGIN
    RETURN Bdos.Call(41, dev, err)
  END SetDevice;

  (* BDOS 33: mount the given device (DeviceSd/FAT32 or DeviceIf/FAT12). *)
  PROCEDURE MountDev*(dev: INTEGER; VAR err: INTEGER): INTEGER;
  BEGIN
    RETURN Bdos.Call(33, dev, err)
  END MountDev;

  PROCEDURE Mount*(VAR err: INTEGER): INTEGER;
  BEGIN
    RETURN Bdos.Call(33, 0, err)
  END Mount;

  PROCEDURE MediaCheck*(VAR err: INTEGER): INTEGER;
  BEGIN
    RETURN Bdos.Call(40, 0, err)
  END MediaCheck;

  PROCEDURE Open*(name: ARRAY OF CHAR; mode: INTEGER;
                  VAR err: INTEGER): INTEGER;
  BEGIN
    RETURN Bdos.Call4(34, SYSTEM.ADR(name), mode, err)
  END Open;

  PROCEDURE Close*(handle: INTEGER; VAR err: INTEGER): INTEGER;
  BEGIN
    RETURN Bdos.Call(37, handle, err)
  END Close;

  PROCEDURE Read*(handle, dst, len: INTEGER; VAR err: INTEGER): INTEGER;
    VAR req: Req;
  BEGIN
    req.a := handle; req.b := dst; req.c := len;
    RETURN Bdos.Call(35, SYSTEM.ADR(req), err)
  END Read;

  PROCEDURE Write*(handle, src, len: INTEGER; VAR err: INTEGER): INTEGER;
    VAR req: Req;
  BEGIN
    req.a := handle; req.b := src; req.c := len;
    RETURN Bdos.Call(36, SYSTEM.ADR(req), err)
  END Write;

  PROCEDURE Delete*(name: ARRAY OF CHAR; VAR err: INTEGER): INTEGER;
  BEGIN
    RETURN Bdos.Call(38, SYSTEM.ADR(name), err)
  END Delete;

  (* BDOS 9: rename an 8.3 entry in place on the selected FAT volume.
     Unlike functions 30..41 this handler returns the FAT_E* code in R0
     directly, so normalise it to 0/-1 with the code in err. *)
  PROCEDURE Rename*(old, new: ARRAY OF CHAR; VAR err: INTEGER): INTEGER;
    VAR req: Req; res: INTEGER;
  BEGIN
    req.a := SYSTEM.ADR(old);
    req.b := SYSTEM.ADR(new);
    res := Bdos.Call(9, SYSTEM.ADR(req), err);
    IF res # 0 THEN
      err := res;
      RETURN -1
    END;
    RETURN 0
  END Rename;

  PROCEDURE Find*(name: ARRAY OF CHAR; VAR entry: Entry;
                  VAR err: INTEGER): INTEGER;
    VAR req: FindReq;
  BEGIN
    req.name := SYSTEM.ADR(name);
    req.out := SYSTEM.ADR(entry);
    RETURN Bdos.Call(39, SYSTEM.ADR(req), err)
  END Find;

  PROCEDURE Next*(VAR entry: Entry; VAR err: INTEGER): INTEGER;
    VAR req: FindReq;
  BEGIN
    req.name := 0;
    req.out := SYSTEM.ADR(entry);
    RETURN Bdos.Call(39, SYSTEM.ADR(req), err)
  END Next;

  (* Copy within the selected FAT volume through the two open handles.
     Returns the number of bytes copied, or -1 with err set; a partial
     destination is deleted on failure. *)
  PROCEDURE Copy*(srcName, dstName: ARRAY OF CHAR; VAR err: INTEGER): INTEGER;
    VAR src, dst, n, w, total, e: INTEGER;
  BEGIN
    src := Open(srcName, OpenRead, err);
    IF src < 0 THEN RETURN -1 END;
    dst := Open(dstName, OpenWrite, err);
    IF dst < 0 THEN
      e := Close(src, e);
      RETURN -1
    END;
    total := 0;
    n := Read(src, SYSTEM.ADR(copyBuf), 512, err);
    WHILE n > 0 DO
      w := Write(dst, SYSTEM.ADR(copyBuf), n, err);
      IF w # n THEN
        IF w >= 0 THEN err := ErrIO END;
        e := Close(src, e); e := Close(dst, e); e := Delete(dstName, e);
        RETURN -1
      END;
      total := total + w;
      n := Read(src, SYSTEM.ADR(copyBuf), 512, err)
    END;
    e := Close(src, e);
    IF n < 0 THEN
      e := Close(dst, e); e := Delete(dstName, e);
      RETURN -1
    END;
    IF Close(dst, err) # 0 THEN
      e := Delete(dstName, e);
      RETURN -1
    END;
    RETURN total
  END Copy;

END Sd.
