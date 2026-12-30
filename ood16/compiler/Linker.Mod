MODULE Linker;
(* M4 on-device assembler/linker for the Emitter listing.  Emitter writes its
   text through Linker's sink methods (which also echo to the console); Linker
   assembles the subset it emits into target code/data words at the active-slot
   target layout: code base 0x10 in CS, statics at DS 0x2000. *)

  IMPORT Out, Sd, SYSTEM;

  CONST
    CodeBase = 16;
    DataBase = 2000H;
    MaxText = 16384;
    MaxCode = 4096;
    MaxData = 4096;
    MaxLabels = 512;
    MaxTok = 16;
    BaseMov = -2048;        (* 0xF800 *)
    BaseAlu = -16384;       (* 0xC000 *)
    BaseLd = -32768;        (* 0x8000 *)
    BaseSt = -24576;        (* 0xA000 *)
    BaseJump = -8192;       (* 0xE000 *)
    BaseNeg = -112;         (* 0xFF90 *)
    NopWord = -16;          (* 0xFFF0 *)
    HaltWord = -1;          (* 0xFFFF *)

  VAR
    textBuf: ARRAY MaxText OF INTEGER;
    textLen, errc: INTEGER;
    textOverflow: BOOLEAN;
    code: ARRAY MaxCode OF INTEGER;
    data: ARRAY MaxData OF INTEGER;
    codeEnd, dataEnd, curAddr: INTEGER;
    labelStart, labelLen, labelVal: ARRAY MaxLabels OF INTEGER;
    labelCount: INTEGER;
    tokStart, tokLen: ARRAY MaxTok OF INTEGER;
    tokN: INTEGER;
    firstHalt: INTEGER;
    numDigits: ARRAY 16 OF INTEGER;
    exeMode: BOOLEAN;
    exeHandle, exeErr, outLen: INTEGER;
    outBuf: ARRAY 512 OF INTEGER;

  PROCEDURE Reset*;
  BEGIN
    textLen := 0;
    textOverflow := FALSE;
    errc := 0;
    labelCount := 0;
    codeEnd := CodeBase;
    dataEnd := DataBase;
    exeMode := FALSE
  END Reset;

  PROCEDURE Append(c: INTEGER);
  BEGIN
    IF textLen < MaxText THEN
      textBuf[textLen] := c;
      textLen := textLen + 1
    ELSE
      textOverflow := TRUE
    END
  END Append;

  PROCEDURE String*(s: ARRAY OF CHAR);
    VAR i: INTEGER; ch: CHAR;
  BEGIN
    Out.String(s);
    i := 0;
    LOOP
      ch := s[i];
      IF ch = 0X THEN EXIT END;
      Append(ORD(ch));
      i := i + 1
    END
  END String;

  PROCEDURE Int*(v, width: INTEGER);
    VAR i, n: INTEGER;
  BEGIN
    Out.Int(v, width);
    IF v = 0 THEN
      Append(48);
      RETURN
    END;
    IF v < 0 THEN
      Append(45);
      n := 0 - v
    ELSE
      n := v
    END;
    i := 0;
    WHILE n > 0 DO
      numDigits[i] := 48 + (n - (n DIV 10) * 10);
      n := n DIV 10;
      i := i + 1
    END;
    WHILE i > 0 DO
      i := i - 1;
      Append(numDigits[i])
    END
  END Int;

  PROCEDURE Char*(ch: CHAR);
  BEGIN
    Out.Char(ch);
    Append(ORD(ch))
  END Char;

  PROCEDURE Ln*;
  BEGIN
    Out.Ln;
    Append(10)
  END Ln;

  PROCEDURE Bad(code: INTEGER);
  BEGIN
    IF errc = 0 THEN errc := code END
  END Bad;

  PROCEDURE TokIs(i: INTEGER; s: ARRAY OF CHAR): BOOLEAN;
    VAR j, ch: INTEGER; ok: BOOLEAN;
  BEGIN
    IF i >= tokN THEN RETURN FALSE END;
    ok := TRUE;
    j := 0;
    LOOP
      IF j >= tokLen[i] THEN EXIT END;
      ch := ORD(s[j]);
      IF ch = 0 THEN ok := FALSE; EXIT END;
      IF textBuf[tokStart[i] + j] # ch THEN ok := FALSE; EXIT END;
      j := j + 1
    END;
    IF ok THEN
      IF s[j] # 0X THEN ok := FALSE END
    END;
    RETURN ok
  END TokIs;

  PROCEDURE ParseNum(i: INTEGER): INTEGER;
    VAR p, q, v, neg, c, d: INTEGER;
  BEGIN
    IF i >= tokN THEN Bad(5); RETURN 0 END;
    p := tokStart[i]; q := tokStart[i] + tokLen[i];
    neg := 0;
    IF p < q THEN
      IF textBuf[p] = 45 THEN neg := 1; p := p + 1 END
    END;
    v := 0;
    WHILE p < q DO
      c := textBuf[p];
      IF c >= 48 THEN IF c <= 57 THEN d := c - 48 ELSE Bad(5); RETURN 0 END
      ELSE Bad(5); RETURN 0
      END;
      v := v * 10 + d;
      p := p + 1
    END;
    IF neg = 1 THEN v := 0 - v END;
    RETURN v
  END ParseNum;

  PROCEDURE IsRegTok(i: INTEGER): BOOLEAN;
    VAR c: INTEGER;
  BEGIN
    IF i >= tokN THEN RETURN FALSE END;
    IF tokLen[i] < 2 THEN RETURN FALSE END;
    c := textBuf[tokStart[i]];
    IF c = 82 THEN RETURN TRUE END;
    IF c = 114 THEN RETURN TRUE END;
    RETURN FALSE
  END IsRegTok;

  PROCEDURE RegTok(i: INTEGER): INTEGER;
    VAR p, q, r, c, d: INTEGER;
  BEGIN
    IF i >= tokN THEN Bad(5); RETURN 0 END;
    p := tokStart[i] + 1; q := tokStart[i] + tokLen[i];
    IF p >= q THEN Bad(5); RETURN 0 END;
    r := 0;
    WHILE p < q DO
      c := textBuf[p];
      IF c >= 48 THEN IF c <= 57 THEN d := c - 48 ELSE d := 99 END
      ELSE d := 99
      END;
      IF d = 99 THEN Bad(5); RETURN 0 END;
      r := r * 10 + d;
      p := p + 1
    END;
    IF r > 15 THEN Bad(8); RETURN 0 END;
    RETURN r
  END RegTok;

  PROCEDURE SameName(s1, l1, s2, l2: INTEGER): BOOLEAN;
    VAR j: INTEGER;
  BEGIN
    IF l1 # l2 THEN RETURN FALSE END;
    j := 0;
    WHILE j < l1 DO
      IF textBuf[s1 + j] # textBuf[s2 + j] THEN RETURN FALSE END;
      j := j + 1
    END;
    RETURN TRUE
  END SameName;

  PROCEDURE FindLabel(i: INTEGER): INTEGER;
    VAR k: INTEGER;
  BEGIN
    IF i >= tokN THEN Bad(6); RETURN -1 END;
    k := 0;
    WHILE k < labelCount DO
      IF SameName(tokStart[i], tokLen[i], labelStart[k], labelLen[k]) THEN
        RETURN labelVal[k]
      END;
      k := k + 1
    END;
    Bad(6);
    RETURN -1
  END FindLabel;

  PROCEDURE StoreLabel;
  BEGIN
    IF labelCount >= MaxLabels THEN Bad(4); RETURN END;
    labelStart[labelCount] := tokStart[0];
    labelLen[labelCount] := tokLen[0];
    labelVal[labelCount] := curAddr;
    labelCount := labelCount + 1
  END StoreLabel;

  PROCEDURE MovWord(rd, rs, imm: INTEGER): INTEGER;
  BEGIN
    RETURN BaseMov + rd * 64 + rs * 4 + imm
  END MovWord;

  PROCEDURE AluWord(f5, rd, op: INTEGER): INTEGER;
  BEGIN
    RETURN BaseAlu + f5 * 256 + rd * 16 + op
  END AluWord;

  PROCEDURE MemWord(isStore: BOOLEAN; rd, rb, off: INTEGER): INTEGER;
    VAR bits, base: INTEGER;
  BEGIN
    bits := off;
    IF bits < 0 THEN bits := bits + 32 END;
    IF isStore THEN base := BaseSt ELSE base := BaseLd END;
    RETURN base + rd * 512 + rb * 32 + bits
  END MemWord;

  PROCEDURE Tokenize(ls, le: INTEGER);
    VAR p, start: INTEGER;
  BEGIN
    tokN := 0;
    p := ls;
    WHILE p < le DO
      IF textBuf[p] # 32 THEN
        start := p;
        LOOP
          IF p >= le THEN EXIT END;
          IF textBuf[p] = 32 THEN EXIT END;
          p := p + 1
        END;
        IF tokN < MaxTok THEN
          tokStart[tokN] := start;
          tokLen[tokN] := p - start;
          IF tokLen[tokN] > 0 THEN
            IF textBuf[start + tokLen[tokN] - 1] = 44 THEN
              tokLen[tokN] := tokLen[tokN] - 1
            END
          END;
          tokN := tokN + 1
        END
      ELSE
        p := p + 1
      END
    END
  END Tokenize;

  PROCEDURE EncodeALU(f5reg, f5imm: INTEGER): INTEGER;
    VAR rd, op: INTEGER;
  BEGIN
    rd := RegTok(1);
    IF IsRegTok(2) THEN
      op := RegTok(2);
      RETURN AluWord(f5reg, rd, op)
    ELSE
      IF f5imm < 0 THEN Bad(5); RETURN 0 END;
      op := ParseNum(2);
      IF op < 0 THEN Bad(8); RETURN 0 END;
      IF op > 15 THEN Bad(8); RETURN 0 END;
      RETURN AluWord(f5imm, rd, op)
    END
  END EncodeALU;

  PROCEDURE EncodeJump(addr, cond: INTEGER): INTEGER;
    VAR target, off, bits: INTEGER;
  BEGIN
    target := FindLabel(1);
    IF errc # 0 THEN RETURN 0 END;
    off := target - (addr + 1);
    IF off < -256 THEN Bad(7); RETURN 0 END;
    IF off > 255 THEN Bad(7); RETURN 0 END;
    bits := off;
    IF bits < 0 THEN bits := bits + 512 END;
    RETURN BaseJump + cond * 512 + bits
  END EncodeJump;

  PROCEDURE EncodeInstruction(addr: INTEGER): INTEGER;
    VAR rd, rs, imm, v, target, off, bits, cond, c: INTEGER;
  BEGIN
    IF TokIs(0, "MOV") THEN
      rd := RegTok(1); rs := RegTok(2); imm := 0;
      IF tokN >= 4 THEN
        IF TokIs(3, "<<") THEN
          IF tokN >= 7 THEN imm := 3 ELSE imm := 1 END
        ELSE
          Bad(5); RETURN 0
        END
      END;
      RETURN MovWord(rd, rs, imm)
    ELSIF TokIs(0, "LDI") THEN
      v := ParseNum(1);
      IF v < 0 THEN Bad(8); RETURN 0 END;
      IF v > 32767 THEN Bad(8); RETURN 0 END;
      RETURN v
    ELSIF TokIs(0, "LWI") THEN
      IF tokN < 2 THEN Bad(5); RETURN 0 END;
      c := textBuf[tokStart[1]];
      IF c = 45 THEN v := ParseNum(1)
      ELSIF c >= 48 THEN
        IF c <= 57 THEN v := ParseNum(1)
        ELSE v := FindLabel(1)
        END
      ELSE
        v := FindLabel(1)
      END;
      IF v < 0 THEN Bad(8); RETURN 0 END;
      IF v > 32767 THEN Bad(8); RETURN 0 END;
      RETURN v
    ELSIF TokIs(0, "ADD") THEN
      RETURN EncodeALU(0, 1)
    ELSIF TokIs(0, "SUB") THEN
      RETURN EncodeALU(2, 3)
    ELSIF TokIs(0, "CMP") THEN
      RETURN EncodeALU(4, 5)
    ELSIF TokIs(0, "XOR") THEN
      RETURN EncodeALU(12, 13)
    ELSIF TokIs(0, "MUL") THEN
      RETURN EncodeALU(28, -1)
    ELSIF TokIs(0, "DIV") THEN
      RETURN EncodeALU(30, -1)
    ELSIF TokIs(0, "LD") THEN
      rd := RegTok(1); rs := RegTok(2); off := ParseNum(3);
      IF off < -16 THEN Bad(8); RETURN 0 END;
      IF off > 15 THEN Bad(8); RETURN 0 END;
      RETURN MemWord(FALSE, rd, rs, off)
    ELSIF TokIs(0, "ST") THEN
      rd := RegTok(1); rs := RegTok(2); off := ParseNum(3);
      IF off < -16 THEN Bad(8); RETURN 0 END;
      IF off > 15 THEN Bad(8); RETURN 0 END;
      RETURN MemWord(TRUE, rd, rs, off)
    ELSIF TokIs(0, "NEG") THEN
      rd := RegTok(1);
      RETURN BaseNeg + rd
    ELSIF TokIs(0, "JMP") THEN
      rd := RegTok(1);
      RETURN MovWord(15, rd, 0)
    ELSIF TokIs(0, "LINK") THEN
      RETURN MovWord(14, 15, 2)
    ELSIF TokIs(0, "NOP") THEN
      RETURN NopWord
    ELSIF TokIs(0, "JZ") THEN
      RETURN EncodeJump(addr, 0)
    ELSIF TokIs(0, "JNZ") THEN
      RETURN EncodeJump(addr, 1)
    ELSIF TokIs(0, "JN") THEN
      RETURN EncodeJump(addr, 4)
    ELSIF TokIs(0, "JNN") THEN
      RETURN EncodeJump(addr, 5)
    ELSE
      Bad(5);
      RETURN 0
    END
  END EncodeInstruction;

  PROCEDURE ProcessLine(ls, le: INTEGER; doEmit: BOOLEAN);
    VAR p, endp, v, target, off, bits, cond, word: INTEGER; isLabel: BOOLEAN;
  BEGIN
    p := ls;
    LOOP
      IF p >= le THEN EXIT END;
      IF textBuf[p] # 32 THEN EXIT END;
      p := p + 1
    END;
    IF p >= le THEN RETURN END;
    IF textBuf[p] = 59 THEN RETURN END;
    endp := le;
    LOOP
      IF endp <= p THEN EXIT END;
      IF textBuf[endp - 1] # 32 THEN EXIT END;
      endp := endp - 1
    END;
    isLabel := FALSE;
    IF endp > p THEN
      IF textBuf[endp - 1] = 58 THEN
        isLabel := TRUE;
        endp := endp - 1
      END
    END;
    Tokenize(p, endp);
    IF tokN = 0 THEN RETURN END;
    IF isLabel THEN
      IF doEmit = FALSE THEN StoreLabel END;
      RETURN
    END;
    IF textBuf[tokStart[0]] = 46 THEN
      IF TokIs(0, ".org") THEN
        IF TokIs(1, "0") THEN
          curAddr := CodeBase
        ELSIF TokIs(1, "0x2000") THEN
          curAddr := DataBase
        ELSE
          Bad(5)
        END
      ELSIF TokIs(0, ".word") THEN
        IF curAddr < DataBase THEN Bad(3); RETURN END;
        IF curAddr - DataBase >= MaxData THEN Bad(3); RETURN END;
        IF doEmit THEN data[curAddr - DataBase] := ParseNum(1) END;
        curAddr := curAddr + 1;
        IF curAddr > dataEnd THEN dataEnd := curAddr END
      ELSE
        Bad(5)
      END;
      RETURN
    END;
    IF curAddr >= DataBase THEN Bad(2); RETURN END;
    IF TokIs(0, "HLT") THEN
      IF firstHalt = 0 THEN
        firstHalt := 1;
        IF exeMode THEN
          IF curAddr + 6 > MaxCode THEN Bad(2); RETURN END;
          IF doEmit THEN
            code[curAddr] := 8160;
            code[curAddr + 1] := MovWord(2, 0, 0);
            code[curAddr + 2] := MemWord(FALSE, 10, 2, 0);
            code[curAddr + 3] := MemWord(FALSE, 11, 2, 1);
            code[curAddr + 4] := -22;
            code[curAddr + 5] := NopWord
          END;
          curAddr := curAddr + 6;
          IF curAddr > codeEnd THEN codeEnd := curAddr END;
          RETURN
        END
      END;
      IF curAddr + 1 > MaxCode THEN Bad(2); RETURN END;
      IF doEmit THEN code[curAddr] := HaltWord END;
      curAddr := curAddr + 1;
      IF curAddr > codeEnd THEN codeEnd := curAddr END;
      RETURN
    END;
    IF curAddr + 1 > MaxCode THEN Bad(2); RETURN END;
    IF doEmit THEN
      word := EncodeInstruction(curAddr);
      IF errc # 0 THEN RETURN END;
      code[curAddr] := word
    END;
    curAddr := curAddr + 1;
    IF curAddr > codeEnd THEN codeEnd := curAddr END
  END ProcessLine;

  PROCEDURE RunPass(doEmit: BOOLEAN): INTEGER;
    VAR p, le: INTEGER;
  BEGIN
    IF doEmit = FALSE THEN
      labelCount := 0;
      codeEnd := CodeBase;
      dataEnd := DataBase
    END;
    curAddr := CodeBase;
    firstHalt := 0;
    p := 0;
    WHILE p < textLen DO
      le := p;
      LOOP
        IF le >= textLen THEN EXIT END;
        IF textBuf[le] = 10 THEN EXIT END;
        le := le + 1
      END;
      ProcessLine(p, le, doEmit);
      IF errc # 0 THEN RETURN errc END;
      IF le < textLen THEN p := le + 1 ELSE p := le END
    END;
    RETURN errc
  END RunPass;

  PROCEDURE FlushBuf;
    VAR n: INTEGER;
  BEGIN
    IF outLen > 0 THEN
      n := Sd.Write(exeHandle, SYSTEM.ADR(outBuf), outLen, exeErr);
      IF n # outLen THEN
        IF exeErr = 0 THEN exeErr := Sd.ErrIO END
      END;
      outLen := 0
    END
  END FlushBuf;

  PROCEDURE PutByte(b: INTEGER);
  BEGIN
    IF outLen >= 512 THEN FlushBuf END;
    outBuf[outLen] := b;
    outLen := outLen + 1
  END PutByte;

  PROCEDURE PutWord(w: INTEGER);
    VAR lo, hi: INTEGER;
  BEGIN
    lo := w - (w DIV 256) * 256;
    IF lo < 0 THEN lo := lo + 256 END;
    hi := (w - lo) DIV 256;
    IF hi < 0 THEN hi := hi + 256 END;
    PutByte(lo);
    PutByte(hi)
  END PutWord;

  PROCEDURE WriteExe*(): INTEGER;
    VAR i, dlen, sum, eb, errRes: INTEGER;
  BEGIN
    IF textOverflow THEN RETURN 1 END;
    exeMode := TRUE;
    errc := 0;
    IF RunPass(FALSE) # 0 THEN exeMode := FALSE; RETURN errc END;
    IF RunPass(TRUE) # 0 THEN exeMode := FALSE; RETURN errc END;
    exeMode := FALSE;
    (* address 0..15: .EXE entry shim, jumping to ood16_entry at 0x10 *)
    code[0] := 26624;
    code[1] := MovWord(0, 0, 1);
    code[2] := -191;
    code[3] := -190;
    code[4] := 0;
    code[5] := -189;
    code[6] := 8160;
    code[7] := MovWord(2, 0, 0);
    code[8] := MemWord(TRUE, 10, 2, 0);
    code[9] := MemWord(TRUE, 11, 2, 1);
    code[10] := 6144;
    code[11] := MovWord(13, 0, 0);
    code[12] := 16;
    code[13] := MovWord(15, 0, 0);
    code[14] := NopWord;
    code[15] := HaltWord;
    dlen := dataEnd - DataBase;
    sum := 0;
    sum := sum + (-16384) + codeEnd;
    i := 0;
    WHILE i < codeEnd DO
      sum := sum + code[i];
      i := i + 1
    END;
    sum := sum + (-12288) + DataBase + dlen;
    i := 0;
    WHILE i < dlen DO
      sum := sum + data[i];
      i := i + 1
    END;
    eb := 0;
    IF Sd.MountDev(Sd.DeviceIf, eb) # 0 THEN RETURN -1 END;
    exeHandle := Sd.Open("HELLO.EXE", Sd.OpenWrite, eb);
    IF exeHandle < 0 THEN RETURN -2 END;
    exeErr := 0;
    outLen := 0;
    PutWord(-11922);
    PutWord(1);
    PutWord(0);
    PutWord(sum);
    PutWord(-16384);
    PutWord(0);
    PutWord(2);
    PutWord(-16384);
    PutWord(0);
    PutWord(codeEnd);
    i := 0;
    WHILE i < codeEnd DO
      PutWord(code[i]);
      i := i + 1
    END;
    PutWord(-12288);
    PutWord(DataBase);
    PutWord(dlen);
    i := 0;
    WHILE i < dlen DO
      PutWord(data[i]);
      i := i + 1
    END;
    FlushBuf;
    errRes := 0;
    IF exeErr # 0 THEN errRes := exeErr END;
    eb := 0;
    IF Sd.Close(exeHandle, eb) # 0 THEN
      IF errRes = 0 THEN errRes := Sd.ErrIO END
    END;
    RETURN errRes
  END WriteExe;

END Linker.
