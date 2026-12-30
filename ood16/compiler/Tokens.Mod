MODULE Tokens;
(* Token categories, keyword ids, operator/punctuation ids and the Token
   record shared by the M4 scanner and parser.  Numeric ids keep the parser
   free of string literals (OPV16 allows only 64 per module). *)

  CONST
    Eof* = 0;
    Ident* = 1;
    Number* = 2;
    String* = 3;
    CharLit* = 4;
    Keyword* = 5;
    Operator* = 6;
    Punct* = 7;
    Error* = 8;

    (* keyword ids *)
    KwArray* = 1;
    KwBegin* = 2;
    KwBy* = 3;
    KwCase* = 4;
    KwConst* = 5;
    KwDiv* = 6;
    KwDo* = 7;
    KwElse* = 8;
    KwElsif* = 9;
    KwEnd* = 10;
    KwExit* = 11;
    KwFalse* = 12;
    KwFor* = 13;
    KwIf* = 14;
    KwImport* = 15;
    KwIn* = 16;
    KwIs* = 17;
    KwLoop* = 18;
    KwMod* = 19;
    KwModule* = 20;
    KwNil* = 21;
    KwOf* = 22;
    KwOr* = 23;
    KwPointer* = 24;
    KwProcedure* = 25;
    KwRecord* = 26;
    KwRepeat* = 27;
    KwReturn* = 28;
    KwThen* = 29;
    KwTo* = 30;
    KwTrue* = 31;
    KwType* = 32;
    KwUntil* = 33;
    KwVar* = 34;
    KwWhile* = 35;
    KwAnd* = 36;
    KwNot* = 37;

    (* two-character operator/punctuation ids; single characters use ORD(ch) *)
    Assign* = 256;
    LE* = 257;
    GE* = 258;
    Range* = 259;

    ChPlus* = 43;
    ChMinus* = 45;
    ChStar* = 42;
    ChSlash* = 47;
    ChEq* = 61;
    ChNe* = 35;
    ChLt* = 60;
    ChGt* = 62;
    ChComma* = 44;
    ChColon* = 58;
    ChSemi* = 59;
    ChDot* = 46;
    ChLParen* = 40;
    ChRParen* = 41;
    ChLBrack* = 91;
    ChRBrack* = 93;
    ChDeref* = 94;
    ChTilde* = 126;
    ChAmp* = 38;
    ChBar* = 124;

  TYPE
    Token* = RECORD
      kind*, id*, start*, len*, line*, col*: INTEGER
    END;

END Tokens.
