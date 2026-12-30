MODULE Emitter;
(* M4 emitter: walks the AST of a module body and its procedures and emits
   Deep16 assembly for the scalar INTEGER/BOOLEAN subset.  Output is a
   self-contained listing:
     ; ood16 asm begin
     .org 0
     ood16_entry:
     ...module body...
     HLT
     ...procedure bodies...
     .org 0x2000
     .word 0 ...
     ; ood16 asm end
   The emitter keeps the M0 contracts: LDI/MOV constant materialisation for
   addresses, explicit delay-slot NOPs, and R0 as the expression result.
   Procedure frames match OPV16: parameters are pushed left to right and sit
   at FP+2+(n-k); locals are at FP-1..-m; LR (R14) and FP (R12) are saved in
   the frame; the epilogue drops the parameters. *)

  IMPORT Ast, Symbols, Tokens, Linker, Source;

  CONST
    DataBase = 2000H;

  VAR
    labelNo, err, curProc, epilogueLabel, checkDepth, exitDepth, trapLabel: INTEGER;
    exitLabels: ARRAY 16 OF INTEGER;
    inProc: BOOLEAN;

  PROCEDURE Both(a, b: BOOLEAN): BOOLEAN;
  BEGIN
    IF a THEN RETURN b END;
    RETURN FALSE
  END Both;

  PROCEDURE Unsupported(code: INTEGER);
  BEGIN
    err := code
  END Unsupported;

  PROCEDURE^ ExprType(n: INTEGER): INTEGER;
  PROCEDURE^ CheckLValue(n: INTEGER): BOOLEAN;
  PROCEDURE^ CheckExpr(n: INTEGER): BOOLEAN;

  PROCEDURE AtChar(start, pos, code: INTEGER): BOOLEAN;
  BEGIN
    RETURN ORD(Source.CharAt(start + pos)) = code
  END AtChar;

  PROCEDURE BuiltinKind(callee: INTEGER): INTEGER;
    VAR s, l: INTEGER;
  BEGIN
    IF callee = 0 THEN RETURN 0 END;
    IF Ast.Kind(callee) # Ast.Ident THEN RETURN 0 END;
    IF Ast.A(callee) >= 0 THEN RETURN 0 END;
    s := Ast.B(callee);
    l := Ast.C(callee);
    IF l = 3 THEN
      IF AtChar(s, 0, 78) THEN
        IF AtChar(s, 1, 69) THEN
          IF AtChar(s, 2, 87) THEN RETURN 1 END
        END
      ELSIF AtChar(s, 0, 73) THEN
        IF AtChar(s, 1, 78) THEN
          IF AtChar(s, 2, 67) THEN RETURN 3 END
        END
      ELSIF AtChar(s, 0, 68) THEN
        IF AtChar(s, 1, 69) THEN
          IF AtChar(s, 2, 67) THEN RETURN 4 END
        END
      END
    ELSIF l = 6 THEN
      IF AtChar(s, 0, 65) THEN
        IF AtChar(s, 1, 83) THEN
          IF AtChar(s, 2, 83) THEN
            IF AtChar(s, 3, 69) THEN
              IF AtChar(s, 4, 82) THEN
                IF AtChar(s, 5, 84) THEN RETURN 2 END
              END
            END
          END
        END
      END
    END;
    RETURN 0
  END BuiltinKind;

  PROCEDURE CheckBuiltin(bk, args: INTEGER): BOOLEAN;
    VAR ok, more: BOOLEAN; k, arg, ty: INTEGER;
  BEGIN
    ok := TRUE; k := 0; more := TRUE;
    WHILE more DO
      IF args = 0 THEN
        more := FALSE
      ELSIF ok = FALSE THEN
        more := FALSE
      ELSIF Ast.Kind(args) # Ast.Arg THEN
        ok := FALSE
      ELSE
        k := k + 1;
        arg := Ast.A(args);
        IF bk = 1 THEN
          IF k # 1 THEN
            ok := FALSE
          ELSIF CheckLValue(arg) = FALSE THEN
            ok := FALSE
          ELSE
            ty := ExprType(arg);
            IF Symbols.TypeKind(ty) # Symbols.KindPointer THEN ok := FALSE END
          END
        ELSIF bk = 2 THEN
          IF k > 2 THEN
            ok := FALSE
          ELSIF CheckExpr(arg) = FALSE THEN
            ok := FALSE
          END
        ELSE
          IF k > 2 THEN
            ok := FALSE
          ELSIF k = 1 THEN
            IF CheckLValue(arg) = FALSE THEN ok := FALSE END
          ELSIF CheckExpr(arg) = FALSE THEN
            ok := FALSE
          END
        END;
        IF ok THEN args := Ast.B(args) END
      END
    END;
    IF bk = 1 THEN
      IF k # 1 THEN ok := FALSE END
    ELSIF bk = 2 THEN
      IF k < 1 THEN ok := FALSE END
    ELSE
      IF k < 1 THEN ok := FALSE END
    END;
    RETURN ok
  END CheckBuiltin;

  PROCEDURE ParamSym(proc, k: INTEGER): INTEGER;
    VAR i, n: INTEGER;
  BEGIN
    n := 0;
    i := 0;
    WHILE i < Symbols.Count() DO
      IF Symbols.Kind(i) = Symbols.SymParam THEN
        IF Symbols.Owner(i) = proc THEN
          n := n + 1;
          IF n = k THEN RETURN i END
        END
      END;
      i := i + 1
    END;
    RETURN -1
  END ParamSym;

  PROCEDURE ExprType(n: INTEGER): INTEGER;
    VAR k, sym, bt, f: INTEGER;
  BEGIN
    IF n = 0 THEN RETURN Symbols.TyNone END;
    k := Ast.Kind(n);
    IF k = Ast.IntLit THEN RETURN Symbols.TyInt END;
    IF k = Ast.Ident THEN
      sym := Ast.A(n);
      IF sym < 0 THEN RETURN Symbols.TyNone END;
      RETURN Symbols.TypeId(sym)
    END;
    IF k = Ast.Field THEN
      bt := ExprType(Ast.A(n));
      IF Symbols.TypeKind(bt) = Symbols.KindPointer THEN bt := Symbols.TypeElem(bt) END;
      IF Symbols.TypeKind(bt) = Symbols.KindRecord THEN
        f := Symbols.FindField(bt, Ast.B(n), Ast.C(n));
        IF f >= 0 THEN RETURN Symbols.FieldType(f) END
      END;
      RETURN Symbols.TyNone
    END;
    IF k = Ast.Index THEN
      bt := ExprType(Ast.A(n));
      IF Symbols.TypeKind(bt) = Symbols.KindArray THEN RETURN Symbols.TypeElem(bt) END;
      RETURN Symbols.TyNone
    END;
    IF k = Ast.Deref THEN
      bt := ExprType(Ast.A(n));
      IF Symbols.TypeKind(bt) = Symbols.KindPointer THEN RETURN Symbols.TypeElem(bt) END;
      RETURN Symbols.TyNone
    END;
    IF k = Ast.Binary THEN RETURN Symbols.TyInt END;
    IF k = Ast.Unary THEN RETURN Symbols.TyInt END;
    IF k = Ast.Call THEN
      IF Ast.Kind(Ast.A(n)) = Ast.Ident THEN
        sym := Ast.A(Ast.A(n));
        IF sym >= 0 THEN RETURN Symbols.TypeId(sym) END
      END;
      RETURN Symbols.TyNone
    END;
    RETURN Symbols.TyNone
  END ExprType;

  PROCEDURE CheckSymLValue(sym: INTEGER): BOOLEAN;
    VAR k: INTEGER;
  BEGIN
    IF sym < 0 THEN RETURN FALSE END;
    k := Symbols.Kind(sym);
    IF k = Symbols.SymVar THEN
      IF Symbols.Owner(sym) = 0 THEN RETURN TRUE END;
      IF inProc THEN
        IF Symbols.Owner(sym) = curProc THEN RETURN TRUE END
      END;
      RETURN FALSE
    END;
    IF k = Symbols.SymParam THEN
      IF inProc THEN
        IF Symbols.Owner(sym) = curProc THEN RETURN TRUE END
      END;
      RETURN FALSE
    END;
    RETURN FALSE
  END CheckSymLValue;

  PROCEDURE CheckLValue(n: INTEGER): BOOLEAN;
    VAR k, sym, bt, f: INTEGER;
  BEGIN
    IF n = 0 THEN RETURN FALSE END;
    k := Ast.Kind(n);
    IF k = Ast.Ident THEN
      sym := Ast.A(n);
      RETURN CheckSymLValue(sym)
    END;
    IF k = Ast.Field THEN
      bt := ExprType(Ast.A(n));
      IF Symbols.TypeKind(bt) = Symbols.KindPointer THEN
        IF CheckExpr(Ast.A(n)) = FALSE THEN RETURN FALSE END;
        bt := Symbols.TypeElem(bt)
      ELSE
        IF CheckLValue(Ast.A(n)) = FALSE THEN RETURN FALSE END
      END;
      IF Symbols.TypeKind(bt) # Symbols.KindRecord THEN RETURN FALSE END;
      f := Symbols.FindField(bt, Ast.B(n), Ast.C(n));
      IF f < 0 THEN RETURN FALSE END;
      RETURN TRUE
    END;
    IF k = Ast.Index THEN
      IF CheckLValue(Ast.A(n)) = FALSE THEN RETURN FALSE END;
      bt := ExprType(Ast.A(n));
      IF Symbols.TypeKind(bt) # Symbols.KindArray THEN RETURN FALSE END;
      RETURN CheckExpr(Ast.B(n))
    END;
    IF k = Ast.Deref THEN
      IF CheckExpr(Ast.A(n)) = FALSE THEN RETURN FALSE END;
      IF Symbols.TypeKind(ExprType(Ast.A(n))) # Symbols.KindPointer THEN RETURN FALSE END;
      RETURN TRUE
    END;
    RETURN FALSE
  END CheckLValue;

  PROCEDURE ConstInt(n: INTEGER): INTEGER;
    VAR k: INTEGER;
  BEGIN
    IF n = 0 THEN RETURN 0 END;
    k := Ast.Kind(n);
    IF k = Ast.IntLit THEN RETURN Ast.A(n) END;
    IF k = Ast.Unary THEN
      IF Ast.A(n) = Tokens.ChMinus THEN RETURN 0 - ConstInt(Ast.B(n)) END
    END;
    RETURN 0
  END ConstInt;

  PROCEDURE CheckCall(n: INTEGER): BOOLEAN;
    VAR callee, sym, args, arg, ps, k, npar: INTEGER;
        ok, more: BOOLEAN;
  BEGIN
    IF n = 0 THEN RETURN FALSE END;
    callee := Ast.A(n);
    IF callee = 0 THEN RETURN FALSE END;
    IF Ast.Kind(callee) # Ast.Ident THEN RETURN FALSE END;
    sym := Ast.A(callee);
    IF sym < 0 THEN
      k := BuiltinKind(callee);
      IF k # 0 THEN RETURN CheckBuiltin(k, Ast.B(n)) END;
      RETURN FALSE
    END;
    IF Symbols.Kind(sym) # Symbols.SymProc THEN RETURN FALSE END;
    IF Symbols.Root(sym) = 0 THEN RETURN FALSE END;
    npar := Symbols.ParamCount(sym);
    k := 0;
    ok := TRUE;
    args := Ast.B(n);
    more := TRUE;
    WHILE more DO
      IF args = 0 THEN
        more := FALSE
      ELSIF ok = FALSE THEN
        more := FALSE
      ELSIF Ast.Kind(args) # Ast.Arg THEN
        ok := FALSE
      ELSE
        k := k + 1;
        IF k > npar THEN
          ok := FALSE
        ELSE
          arg := Ast.A(args);
          ps := ParamSym(sym, k);
          IF ps < 0 THEN
            ok := FALSE
          ELSIF Symbols.VarPar(ps) # 0 THEN
            IF CheckLValue(arg) = FALSE THEN ok := FALSE END
          ELSE
            IF CheckExpr(arg) = FALSE THEN ok := FALSE END
          END;
          IF ok THEN args := Ast.B(args) END
        END
      END
    END;
    IF k # npar THEN ok := FALSE END;
    RETURN ok
  END CheckCall;

  PROCEDURE CheckExpr(n: INTEGER): BOOLEAN;
    VAR k, op: INTEGER;
  BEGIN
    IF n = 0 THEN RETURN FALSE END;
    k := Ast.Kind(n);
    IF k = Ast.IntLit THEN RETURN TRUE END;
    IF k = Ast.Ident THEN RETURN CheckLValue(n) END;
    IF k = Ast.Field THEN RETURN CheckLValue(n) END;
    IF k = Ast.Index THEN RETURN CheckLValue(n) END;
    IF k = Ast.Deref THEN RETURN CheckLValue(n) END;
    IF k = Ast.Unary THEN
      op := Ast.A(n);
      IF op = Tokens.ChMinus THEN RETURN CheckExpr(Ast.B(n)) END;
      IF op = Tokens.ChTilde THEN RETURN CheckExpr(Ast.B(n)) END;
      RETURN FALSE
    END;
    IF k = Ast.Binary THEN
      op := Ast.A(n);
      IF op = Tokens.ChPlus THEN RETURN Both(CheckExpr(Ast.B(n)), CheckExpr(Ast.C(n))) END;
      IF op = Tokens.ChMinus THEN RETURN Both(CheckExpr(Ast.B(n)), CheckExpr(Ast.C(n))) END;
      IF op = Tokens.ChStar THEN RETURN Both(CheckExpr(Ast.B(n)), CheckExpr(Ast.C(n))) END;
      IF op = Tokens.KwDiv THEN RETURN Both(CheckExpr(Ast.B(n)), CheckExpr(Ast.C(n))) END;
      IF op = Tokens.KwMod THEN RETURN Both(CheckExpr(Ast.B(n)), CheckExpr(Ast.C(n))) END;
      IF op = Tokens.ChEq THEN RETURN Both(CheckExpr(Ast.B(n)), CheckExpr(Ast.C(n))) END;
      IF op = Tokens.ChNe THEN RETURN Both(CheckExpr(Ast.B(n)), CheckExpr(Ast.C(n))) END;
      IF op = Tokens.ChLt THEN RETURN Both(CheckExpr(Ast.B(n)), CheckExpr(Ast.C(n))) END;
      IF op = Tokens.LE THEN RETURN Both(CheckExpr(Ast.B(n)), CheckExpr(Ast.C(n))) END;
      IF op = Tokens.ChGt THEN RETURN Both(CheckExpr(Ast.B(n)), CheckExpr(Ast.C(n))) END;
      IF op = Tokens.GE THEN RETURN Both(CheckExpr(Ast.B(n)), CheckExpr(Ast.C(n))) END;
      RETURN FALSE
    END;
    IF k = Ast.Call THEN RETURN CheckCall(n) END;
    RETURN FALSE
  END CheckExpr;

  PROCEDURE CheckStmt(n: INTEGER): BOOLEAN;
    VAR k: INTEGER; ok: BOOLEAN;
  BEGIN
    IF n = 0 THEN RETURN TRUE END;
    k := Ast.Kind(n);
    IF k = Ast.Seq THEN
      RETURN Both(CheckStmt(Ast.A(n)), CheckStmt(Ast.B(n)))
    END;
    IF k = Ast.Assign THEN
      RETURN Both(CheckLValue(Ast.A(n)), CheckExpr(Ast.B(n)))
    END;
    IF k = Ast.IfStmt THEN
      RETURN Both(CheckExpr(Ast.A(n)), Both(CheckStmt(Ast.B(n)), CheckStmt(Ast.C(n))))
    END;
    IF k = Ast.WhileStmt THEN
      checkDepth := checkDepth + 1;
      ok := CheckStmt(Ast.B(n));
      checkDepth := checkDepth - 1;
      RETURN Both(CheckExpr(Ast.A(n)), ok)
    END;
    IF k = Ast.RepeatStmt THEN
      checkDepth := checkDepth + 1;
      ok := CheckStmt(Ast.A(n));
      checkDepth := checkDepth - 1;
      RETURN Both(ok, CheckExpr(Ast.B(n)))
    END;
    IF k = Ast.ForStmt THEN
      IF CheckSymLValue(Ast.A(n)) = FALSE THEN RETURN FALSE END;
      IF CheckExpr(Ast.B(n)) = FALSE THEN RETURN FALSE END;
      IF CheckExpr(Ast.C(n)) = FALSE THEN RETURN FALSE END;
      IF Ast.D(n) # 0 THEN
        IF ConstInt(Ast.D(n)) = 0 THEN RETURN FALSE END
      END;
      checkDepth := checkDepth + 1;
      ok := CheckStmt(Ast.E(n));
      checkDepth := checkDepth - 1;
      RETURN ok
    END;
    IF k = Ast.LoopStmt THEN
      checkDepth := checkDepth + 1;
      ok := CheckStmt(Ast.A(n));
      checkDepth := checkDepth - 1;
      RETURN ok
    END;
    IF k = Ast.ExitStmt THEN
      IF checkDepth > 0 THEN RETURN TRUE END;
      RETURN FALSE
    END;
    IF k = Ast.ReturnStmt THEN
      IF inProc = FALSE THEN RETURN FALSE END;
      IF Ast.A(n) = 0 THEN RETURN TRUE END;
      RETURN CheckExpr(Ast.A(n))
    END;
    IF k = Ast.CallStmt THEN
      IF Ast.Kind(Ast.A(n)) # Ast.Call THEN RETURN FALSE END;
      RETURN CheckCall(Ast.A(n))
    END;
    RETURN FALSE
  END CheckStmt;

  PROCEDURE CheckProc(proc: INTEGER): BOOLEAN;
  BEGIN
    IF Symbols.ParamCount(proc) > 14 THEN RETURN FALSE END;
    IF Symbols.LocalCount(proc) > 15 THEN RETURN FALSE END;
    curProc := proc;
    inProc := TRUE;
    checkDepth := 0;
    RETURN CheckStmt(Symbols.Root(proc))
  END CheckProc;

  PROCEDURE Reg(r: INTEGER);
  BEGIN
    Linker.String("R");
    Linker.Int(r, 0)
  END Reg;

  PROCEDURE Line0(s: ARRAY OF CHAR);
  BEGIN
    Linker.String(s);
    Linker.Ln
  END Line0;

  PROCEDURE Line1Imm(s: ARRAY OF CHAR; v: INTEGER);
  BEGIN
    Linker.String(s);
    Linker.String(" ");
    Linker.Int(v, 0);
    Linker.Ln
  END Line1Imm;

  PROCEDURE Line1Reg(s: ARRAY OF CHAR; r: INTEGER);
  BEGIN
    Linker.String(s);
    Linker.String(" ");
    Reg(r);
    Linker.Ln
  END Line1Reg;

  PROCEDURE Line2Reg(s: ARRAY OF CHAR; a, b: INTEGER);
  BEGIN
    Linker.String(s);
    Linker.String(" ");
    Reg(a);
    Linker.String(", ");
    Reg(b);
    Linker.Ln
  END Line2Reg;

  PROCEDURE Line2Imm(s: ARRAY OF CHAR; a: INTEGER; b: INTEGER);
  BEGIN
    Linker.String(s);
    Linker.String(" ");
    Reg(a);
    Linker.String(", ");
    Linker.Int(b, 0);
    Linker.Ln
  END Line2Imm;

  PROCEDURE LineStore(s: ARRAY OF CHAR; a, b, off: INTEGER);
  BEGIN
    Linker.String(s);
    Linker.String(" ");
    Reg(a);
    Linker.String(", ");
    Reg(b);
    Linker.String(", ");
    Linker.Int(off, 0);
    Linker.Ln
  END LineStore;

  PROCEDURE LineBranch(cond: ARRAY OF CHAR; l: INTEGER);
  BEGIN
    Linker.String(cond);
    Linker.String(" L");
    Linker.Int(l, 0);
    Linker.Ln
  END LineBranch;

  PROCEDURE Nop; BEGIN Line0("NOP") END Nop;
  PROCEDURE Halt; BEGIN Line0("HLT") END Halt;
  PROCEDURE Mov(a, b: INTEGER); BEGIN Line2Reg("MOV", a, b) END Mov;
  PROCEDURE Ldi(v: INTEGER); BEGIN Line1Imm("LDI", v) END Ldi;
  PROCEDURE Lwi(v: INTEGER); BEGIN Line1Imm("LWI", v) END Lwi;
  PROCEDURE Add(a, b: INTEGER); BEGIN Line2Reg("ADD", a, b) END Add;
  PROCEDURE Sub(a, b: INTEGER); BEGIN Line2Reg("SUB", a, b) END Sub;
  PROCEDURE Mul(a, b: INTEGER); BEGIN Line2Reg("MUL", a, b) END Mul;
  PROCEDURE Div(a, b: INTEGER); BEGIN Line2Reg("DIV", a, b) END Div;
  PROCEDURE Neg(r: INTEGER); BEGIN Line1Reg("NEG", r) END Neg;
  PROCEDURE Xor(a, b: INTEGER); BEGIN Line2Reg("XOR", a, b) END Xor;
  PROCEDURE XorImm(a, v: INTEGER); BEGIN Line2Imm("XOR", a, v) END XorImm;
  PROCEDURE CmpReg(a, b: INTEGER); BEGIN Line2Reg("CMP", a, b) END CmpReg;
  PROCEDURE CmpImm(a, v: INTEGER); BEGIN Line2Imm("CMP", a, v) END CmpImm;
  PROCEDURE Ld(a, b, off: INTEGER); BEGIN LineStore("LD", a, b, off) END Ld;
  PROCEDURE St(a, b, off: INTEGER); BEGIN LineStore("ST", a, b, off) END St;
  PROCEDURE AddImm(a, v: INTEGER); BEGIN Line2Imm("ADD", a, v) END AddImm;
  PROCEDURE SubImm(a, v: INTEGER); BEGIN Line2Imm("SUB", a, v) END SubImm;
  PROCEDURE Jz(l: INTEGER); BEGIN LineBranch("JZ", l) END Jz;
  PROCEDURE Jnz(l: INTEGER); BEGIN LineBranch("JNZ", l) END Jnz;
  PROCEDURE Jn(l: INTEGER); BEGIN LineBranch("JN", l) END Jn;
  PROCEDURE Jnn(l: INTEGER); BEGIN LineBranch("JNN", l) END Jnn;
  PROCEDURE Link; BEGIN Line0("LINK") END Link;
  PROCEDURE JmpReg(r: INTEGER); BEGIN Line1Reg("JMP", r) END JmpReg;

  PROCEDURE Jump(l: INTEGER);
  BEGIN
    CmpReg(0, 0);
    Jz(l);
    Nop
  END Jump;

  PROCEDURE LwiProc(sym: INTEGER);
  BEGIN
    Linker.String("LWI P");
    Linker.Int(sym, 0);
    Linker.Ln
  END LwiProc;

  PROCEDURE LabelProc(sym: INTEGER);
  BEGIN
    Linker.String("P");
    Linker.Int(sym, 0);
    Linker.String(":");
    Linker.Ln
  END LabelProc;

  PROCEDURE NewLabel(): INTEGER;
  BEGIN
    labelNo := labelNo + 1;
    RETURN labelNo
  END NewLabel;

  PROCEDURE Label(l: INTEGER);
  BEGIN
    Linker.String("L");
    Linker.Int(l, 0);
    Linker.String(":");
    Linker.Ln
  END Label;

  PROCEDURE LoadImm(v: INTEGER);
    VAR half: INTEGER;
  BEGIN
    IF v <= 32767 THEN
      Lwi(v)
    ELSE
      half := v DIV 2;
      Ldi(half);
      IF (v - half * 2) # 0 THEN Line0("MOV R0, R0 << 1 + 1")
      ELSE Line0("MOV R0, R0 << 1") END
    END
  END LoadImm;

  PROCEDURE PushR0;
  BEGIN
    SubImm(13, 1);
    St(0, 13, 0)
  END PushR0;

  PROCEDURE PopR2;
  BEGIN
    Ld(2, 13, 0);
    St(6, 13, 0);
    AddImm(13, 1)
  END PopR2;

  PROCEDURE SignedLess;
    VAR diff, t, f, e: INTEGER;
  BEGIN
    diff := NewLabel(); t := NewLabel(); f := NewLabel(); e := NewLabel();
    Mov(5, 2);
    Xor(5, 0);
    Jn(diff); Nop;
    Sub(2, 0);
    Jn(t); Nop;
    CmpReg(0, 0); Jz(f); Nop;
    Label(diff);
    CmpImm(2, 0);
    Jn(t); Nop;
    Label(f);
    Ldi(0);
    CmpReg(0, 0); Jz(e); Nop;
    Label(t);
    Ldi(1);
    Label(e)
  END SignedLess;

  PROCEDURE SwapR2R0;
  BEGIN
    Mov(3, 0);
    Mov(0, 2);
    Mov(2, 3)
  END SwapR2R0;

  PROCEDURE Trap(code: INTEGER);
  BEGIN
    Ldi(code);
    PushR0;
    Jump(trapLabel)
  END Trap;

  PROCEDURE NilCheck;
    VAR ok: INTEGER;
  BEGIN
    ok := NewLabel();
    CmpImm(0, 0);
    Jnz(ok); Nop;
    Trap(1);
    Label(ok)
  END NilCheck;

  PROCEDURE FpAddr(r, off: INTEGER);
  BEGIN
    Mov(r, 12);
    IF off > 0 THEN
      AddImm(r, off)
    ELSIF off < 0 THEN
      SubImm(r, 0 - off)
    END
  END FpAddr;

  PROCEDURE AddR0Const(v: INTEGER);
  BEGIN
    IF v > 0 THEN
      IF v <= 15 THEN
        AddImm(0, v)
      ELSE
        Mov(3, 0);
        LoadImm(v);
        Add(3, 0);
        Mov(0, 3)
      END
    END
  END AddR0Const;

  PROCEDURE^ EmitExpr(n: INTEGER);

  PROCEDURE^ EmitLoad(n: INTEGER);

  PROCEDURE EmitSymAddr(sym: INTEGER);
    VAR k, off: INTEGER;
  BEGIN
    k := Symbols.Kind(sym);
    IF k = Symbols.SymVar THEN
      IF Symbols.Owner(sym) = 0 THEN
        LoadImm(DataBase + Symbols.Offset(sym))
      ELSE
        off := Symbols.Offset(sym);
        FpAddr(0, off)
      END
    ELSIF k = Symbols.SymParam THEN
      off := Symbols.Offset(sym);
      IF Symbols.VarPar(sym) # 0 THEN
        FpAddr(2, off);
        Ld(0, 2, 0)
      ELSE
        FpAddr(0, off)
      END
    ELSE
      Unsupported(52)
    END
  END EmitSymAddr;

  PROCEDURE EmitAddr(n: INTEGER);
    VAR k, f, bt, elem, hi, l1, l2: INTEGER;
  BEGIN
    IF err # 0 THEN RETURN END;
    IF n = 0 THEN Unsupported(50); RETURN END;
    k := Ast.Kind(n);
    IF k = Ast.Ident THEN
      EmitSymAddr(Ast.A(n))
    ELSIF k = Ast.Field THEN
      bt := ExprType(Ast.A(n));
      IF Symbols.TypeKind(bt) = Symbols.KindPointer THEN
        EmitLoad(Ast.A(n));
        IF err = 0 THEN NilCheck END;
        bt := Symbols.TypeElem(bt)
      ELSE
        EmitAddr(Ast.A(n))
      END;
      IF err = 0 THEN
        f := Symbols.FindField(bt, Ast.B(n), Ast.C(n));
        IF f < 0 THEN Unsupported(55)
        ELSE AddR0Const(Symbols.FieldOffset(f)) END
      END
    ELSIF k = Ast.Deref THEN
      EmitLoad(Ast.A(n));
      IF err = 0 THEN NilCheck END
    ELSIF k = Ast.Index THEN
      bt := ExprType(Ast.A(n));
      EmitAddr(Ast.A(n));
      IF err = 0 THEN
        PushR0;
        EmitExpr(Ast.B(n));
        IF err = 0 THEN
          hi := Symbols.TypeLen(bt);
          IF hi > 0 THEN
            Mov(1, 0);
            l1 := NewLabel(); l2 := NewLabel();
            CmpImm(1, 0);
            Jnn(l1); Nop;
            Trap(2);
            Label(l1);
            LoadImm(hi);
            Mov(3, 0);
            CmpReg(1, 3);
            Jn(l2); Nop;
            Trap(2);
            Label(l2);
            Mov(0, 1)
          END;
          elem := Symbols.TypeSize(Symbols.TypeElem(bt));
          IF elem > 1 THEN
            PushR0;
            LoadImm(elem);
            PopR2;
            Mul(2, 0);
            Mov(0, 2)
          END;
          PopR2;
          Add(2, 0);
          Mov(0, 2)
        END
      END
    ELSE
      Unsupported(51)
    END
  END EmitAddr;

  PROCEDURE EmitLoad(n: INTEGER);
  BEGIN
    EmitAddr(n);
    IF err = 0 THEN
      Mov(2, 0);
      Ld(0, 2, 0)
    END
  END EmitLoad;

  PROCEDURE EmitBuiltin(bk, args: INTEGER);
    VAR arg, ty, sz, l1, l2: INTEGER;
  BEGIN
    IF bk = 1 THEN
      (* NEW(p): header at R11, zero the fields, object pointer R11+1. *)
      IF args = 0 THEN Unsupported(70); RETURN END;
      arg := Ast.A(args);
      ty := ExprType(arg);
      sz := Symbols.TypeSize(Symbols.TypeElem(ty));
      Mov(2, 11);
      St(6, 2, 0);
      IF sz > 0 THEN
        Mov(3, 11);
        AddImm(3, 1);
        LoadImm(sz);
        Mov(4, 0);
        l1 := NewLabel(); l2 := NewLabel();
        Label(l1);
        CmpImm(4, 0);
        Jz(l2); Nop;
        St(6, 3, 0);
        AddImm(3, 1);
        SubImm(4, 1);
        Jump(l1);
        Label(l2)
      END;
      sz := sz + 1;
      LoadImm(sz);
      Add(11, 0);
      Mov(0, 2);
      AddImm(0, 1);
      PushR0;
      EmitAddr(arg);
      IF err = 0 THEN
        Mov(2, 0);
        Ld(0, 13, 0);
        St(6, 13, 0);
        AddImm(13, 1);
        St(0, 2, 0)
      END
    ELSIF bk = 2 THEN
      IF args = 0 THEN Unsupported(71); RETURN END;
      EmitExpr(Ast.A(args));
      IF err = 0 THEN
        l1 := NewLabel();
        CmpImm(0, 0);
        Jnz(l1); Nop;
        Trap(4);
        Label(l1)
      END
    ELSE
      (* INC/DEC(x [, n]) *)
      IF args = 0 THEN Unsupported(72); RETURN END;
      arg := Ast.A(args);
      IF Ast.B(args) # 0 THEN
        EmitExpr(Ast.A(Ast.B(args)))
      ELSE
        Ldi(1)
      END;
      IF err = 0 THEN
        PushR0;
        EmitAddr(arg);
        IF err = 0 THEN
          Mov(3, 0);
          Ld(0, 3, 0);
          Ld(4, 13, 0);
          St(6, 13, 0);
          AddImm(13, 1);
          IF bk = 4 THEN Sub(0, 4) ELSE Add(0, 4) END;
          St(0, 3, 0)
        END
      END
    END
  END EmitBuiltin;

  PROCEDURE EmitCall(n: INTEGER);
    VAR callee, sym, args, arg, ps, k: INTEGER;
        more: BOOLEAN;
  BEGIN
    IF err # 0 THEN RETURN END;
    callee := Ast.A(n);
    sym := Ast.A(callee);
    IF sym < 0 THEN
      k := BuiltinKind(callee);
      IF k # 0 THEN EmitBuiltin(k, Ast.B(n)); RETURN END;
      Unsupported(54);
      RETURN
    END;
    k := 0;
    args := Ast.B(n);
    more := TRUE;
    WHILE more DO
      IF args = 0 THEN
        more := FALSE
      ELSIF Ast.Kind(args) # Ast.Arg THEN
        Unsupported(53); more := FALSE
      ELSE
        k := k + 1;
        ps := ParamSym(sym, k);
        IF ps < 0 THEN
          Unsupported(54); more := FALSE
        ELSE
          arg := Ast.A(args);
          IF Symbols.VarPar(ps) # 0 THEN
            EmitAddr(arg)
          ELSE
            EmitExpr(arg)
          END;
          IF err = 0 THEN PushR0 END;
          args := Ast.B(args)
        END
      END
    END;
    IF err = 0 THEN
      LwiProc(sym);
      Mov(4, 0);
      Link;
      JmpReg(4);
      Nop
    END
  END EmitCall;

  PROCEDURE EmitExpr(n: INTEGER);
    VAR k, op, sym, t, f, e: INTEGER;
  BEGIN
    IF err # 0 THEN RETURN END;
    k := Ast.Kind(n);
    IF k = Ast.IntLit THEN
      LoadImm(Ast.A(n))
    ELSIF k = Ast.Ident THEN
      EmitLoad(n)
    ELSIF k = Ast.Field THEN
      EmitLoad(n)
    ELSIF k = Ast.Index THEN
      EmitLoad(n)
    ELSIF k = Ast.Deref THEN
      EmitLoad(n)
    ELSIF k = Ast.Unary THEN
      op := Ast.A(n);
      EmitExpr(Ast.B(n));
      IF op = Tokens.ChMinus THEN
        Neg(0)
      ELSIF op = Tokens.ChTilde THEN
        XorImm(0, 0)
      ELSE
        Unsupported(31)
      END
    ELSIF k = Ast.Binary THEN
      op := Ast.A(n);
      IF op = Tokens.ChPlus THEN
        EmitExpr(Ast.B(n)); PushR0; EmitExpr(Ast.C(n)); PopR2;
        Add(2, 0); Mov(0, 2)
      ELSIF op = Tokens.ChMinus THEN
        EmitExpr(Ast.B(n)); PushR0; EmitExpr(Ast.C(n)); PopR2;
        Sub(2, 0); Mov(0, 2)
      ELSIF op = Tokens.ChStar THEN
        EmitExpr(Ast.B(n)); PushR0; EmitExpr(Ast.C(n)); PopR2;
        Mul(2, 0); Mov(0, 2)
      ELSIF op = Tokens.KwDiv THEN
        EmitExpr(Ast.B(n)); PushR0; EmitExpr(Ast.C(n)); PopR2;
        Mov(4, 0); Mov(0, 2); Div(0, 4)
      ELSIF op = Tokens.KwMod THEN
        EmitExpr(Ast.B(n)); PushR0; EmitExpr(Ast.C(n)); PopR2;
        Mov(4, 0); Mov(0, 2); Div(0, 4);
        Mul(4, 0); Sub(2, 4); Mov(0, 2)
      ELSE
        (* comparisons: left in R2, right in R0 *)
        EmitExpr(Ast.B(n)); PushR0; EmitExpr(Ast.C(n)); PopR2;
        IF op = Tokens.ChEq THEN
          t := NewLabel(); e := NewLabel();
          CmpReg(2, 0);
          Jz(t); Nop;
          Ldi(0);
          CmpReg(0, 0); Jz(e); Nop;
          Label(t); Ldi(1); Label(e)
        ELSIF op = Tokens.ChNe THEN
          t := NewLabel(); e := NewLabel();
          CmpReg(2, 0);
          Jnz(t); Nop;
          Ldi(0);
          CmpReg(0, 0); Jz(e); Nop;
          Label(t); Ldi(1); Label(e)
        ELSIF op = Tokens.ChLt THEN
          SignedLess
        ELSIF op = Tokens.ChGt THEN
          SwapR2R0;
          SignedLess
        ELSIF op = Tokens.LE THEN
          SwapR2R0;
          SignedLess;
          XorImm(0, 0)
        ELSIF op = Tokens.GE THEN
          SignedLess;
          XorImm(0, 0)
        ELSE
          Unsupported(34)
        END
      END
    ELSIF k = Ast.Call THEN
      EmitCall(n)
    ELSE
      Unsupported(35)
    END
  END EmitExpr;

  PROCEDURE EmitStmt(n: INTEGER);
    VAR k, l1, l2, sym, step: INTEGER;
  BEGIN
    IF err # 0 THEN RETURN END;
    IF n = 0 THEN RETURN END;
    k := Ast.Kind(n);
    IF k = Ast.Seq THEN
      EmitStmt(Ast.A(n));
      IF err = 0 THEN EmitStmt(Ast.B(n)) END
    ELSIF k = Ast.Assign THEN
      EmitExpr(Ast.B(n));
      IF err = 0 THEN
        PushR0;
        EmitAddr(Ast.A(n));
        IF err = 0 THEN
          Mov(2, 0);
          Ld(0, 13, 0);
          St(6, 13, 0);
          AddImm(13, 1);
          St(0, 2, 0)
        END
      END
    ELSIF k = Ast.CallStmt THEN
      IF Ast.Kind(Ast.A(n)) = Ast.Call THEN
        EmitCall(Ast.A(n))
      ELSE
        Unsupported(41)
      END
    ELSIF k = Ast.ReturnStmt THEN
      IF Ast.A(n) # 0 THEN EmitExpr(Ast.A(n)) END;
      IF err = 0 THEN Jump(epilogueLabel) END
    ELSIF k = Ast.IfStmt THEN
      l1 := NewLabel(); l2 := NewLabel();
      EmitExpr(Ast.A(n));
      IF err = 0 THEN
        CmpImm(0, 0);
        Jz(l1); Nop;
        EmitStmt(Ast.B(n));
        IF err = 0 THEN
          Jump(l2);
          Label(l1);
          EmitStmt(Ast.C(n));
          Label(l2)
        END
      END
    ELSIF k = Ast.WhileStmt THEN
      l1 := NewLabel(); l2 := NewLabel();
      IF exitDepth >= 16 THEN Unsupported(60); RETURN END;
      exitLabels[exitDepth] := l2; exitDepth := exitDepth + 1;
      Label(l1);
      EmitExpr(Ast.A(n));
      IF err = 0 THEN
        CmpImm(0, 0);
        Jz(l2); Nop;
        EmitStmt(Ast.B(n));
        IF err = 0 THEN
          Jump(l1);
          Label(l2)
        END
      END;
      exitDepth := exitDepth - 1
    ELSIF k = Ast.RepeatStmt THEN
      l1 := NewLabel(); l2 := NewLabel();
      IF exitDepth >= 16 THEN Unsupported(60); RETURN END;
      exitLabels[exitDepth] := l2; exitDepth := exitDepth + 1;
      Label(l1);
      EmitStmt(Ast.A(n));
      IF err = 0 THEN
        EmitExpr(Ast.B(n));
        IF err = 0 THEN
          CmpImm(0, 0);
          Jz(l1); Nop;
          Label(l2)
        END
      END;
      exitDepth := exitDepth - 1
    ELSIF k = Ast.LoopStmt THEN
      l1 := NewLabel(); l2 := NewLabel();
      IF exitDepth >= 16 THEN Unsupported(60); RETURN END;
      exitLabels[exitDepth] := l2; exitDepth := exitDepth + 1;
      Label(l1);
      EmitStmt(Ast.A(n));
      IF err = 0 THEN
        Jump(l1);
        Label(l2)
      END;
      exitDepth := exitDepth - 1
    ELSIF k = Ast.ExitStmt THEN
      IF exitDepth > 0 THEN
        Jump(exitLabels[exitDepth - 1])
      ELSE
        Unsupported(61)
      END
    ELSIF k = Ast.ForStmt THEN
      sym := Ast.A(n);
      l1 := NewLabel(); l2 := NewLabel();
      IF Ast.D(n) = 0 THEN step := 1 ELSE step := ConstInt(Ast.D(n)) END;
      EmitExpr(Ast.B(n));
      IF err = 0 THEN
        PushR0;
        EmitSymAddr(sym);
        IF err = 0 THEN
          Mov(2, 0);
          Ld(0, 13, 0);
          St(6, 13, 0);
          AddImm(13, 1);
          St(0, 2, 0)
        END
      END;
      IF exitDepth >= 16 THEN Unsupported(60); RETURN END;
      exitLabels[exitDepth] := l2; exitDepth := exitDepth + 1;
      IF err = 0 THEN
        Label(l1);
        EmitSymAddr(sym);
        IF err = 0 THEN
          Mov(2, 0);
          Ld(0, 2, 0)
        END;
        IF err = 0 THEN
          PushR0;
          EmitExpr(Ast.C(n));
          IF err = 0 THEN
            PopR2;
            IF step >= 0 THEN
              SwapR2R0; SignedLess; XorImm(0, 0)
            ELSE
              SignedLess; XorImm(0, 0)
            END;
            CmpImm(0, 0); Jz(l2); Nop;
            EmitStmt(Ast.E(n));
            IF err = 0 THEN
              EmitSymAddr(sym);
              IF err = 0 THEN
                Mov(2, 0);
                Ld(0, 2, 0);
                IF step = 1 THEN
                  AddImm(0, 1)
                ELSIF step = -1 THEN
                  SubImm(0, 1)
                ELSIF step > 0 THEN
                  Mov(3, 0); LoadImm(step); Add(3, 0); Mov(0, 3)
                ELSE
                  Mov(3, 0); LoadImm(0 - step); Sub(3, 0); Mov(0, 3)
                END;
                St(0, 2, 0)
              END
            END;
            IF err = 0 THEN
              Jump(l1);
              Label(l2)
            END
          END
        END
      END;
      exitDepth := exitDepth - 1
    ELSE
      Unsupported(40)
    END
  END EmitStmt;

  PROCEDURE EmitProc(proc: INTEGER);
    VAR locals, params, i: INTEGER;
  BEGIN
    curProc := proc;
    inProc := TRUE;
    params := Symbols.ParamCount(proc);
    locals := Symbols.LocalCount(proc);
    epilogueLabel := NewLabel();
    LabelProc(proc);
    SubImm(13, 1);
    St(14, 13, 0);
    SubImm(13, 1);
    St(12, 13, 0);
    Mov(12, 13);
    IF locals > 0 THEN
      SubImm(13, locals);
      i := 1;
      WHILE i <= locals DO
        St(6, 12, 0 - i);
        i := i + 1
      END
    END;
    EmitStmt(Symbols.Root(proc));
    Label(epilogueLabel);
    Mov(13, 12);
    Ld(12, 13, 0);
    AddImm(13, 1);
    Ld(14, 13, 0);
    AddImm(13, 1);
    IF params > 0 THEN AddImm(13, params) END;
    JmpReg(14);
    Nop;
    inProc := FALSE;
    curProc := 0
  END EmitProc;

  PROCEDURE Emit*(root: INTEGER): INTEGER;
    VAR i, cells, proc: INTEGER;
  BEGIN
    err := 0;
    IF root = 0 THEN RETURN -1 END;
    curProc := 0;
    inProc := FALSE;
    checkDepth := 0;
    exitDepth := 0;
    IF CheckStmt(root) = FALSE THEN RETURN -2 END;
    i := 0;
    WHILE i < Symbols.Count() DO
      IF Symbols.Kind(i) = Symbols.SymProc THEN
        IF Symbols.Root(i) # 0 THEN
          IF CheckProc(i) = FALSE THEN RETURN -3 END
        END
      END;
      i := i + 1
    END;
    inProc := FALSE;
    curProc := 0;
    exitDepth := 0;
    labelNo := 0;
    trapLabel := NewLabel();
    Line0("; ood16 asm begin");
    Line0(".org 0");
    Line0("ood16_entry:");
    Ldi(0);
    Mov(6, 0);
    LoadImm(DataBase + Symbols.DataCells());
    Mov(11, 0);
    EmitStmt(root);
    IF err # 0 THEN RETURN err END;
    Halt;
    i := 0;
    WHILE i < Symbols.Count() DO
      IF Symbols.Kind(i) = Symbols.SymProc THEN
        IF Symbols.Root(i) # 0 THEN
          EmitProc(i);
          IF err # 0 THEN RETURN err END
        END
      END;
      i := i + 1
    END;
    Label(trapLabel);
    Halt;
    Line0(".org 0x2000");
    cells := Symbols.DataCells();
    i := 0;
    WHILE i < cells DO
      Line0(".word 0");
      i := i + 1
    END;
    Line0("; ood16 asm end");
    RETURN 0
  END Emit;

END Emitter.
