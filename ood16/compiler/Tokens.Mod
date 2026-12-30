MODULE Tokens;
(* Token categories shared by the M4 scanner and parser.  The scanner stores
   the lexeme as an offset/length into the Source buffer; the category only
   says how the parser should interpret it. *)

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

  TYPE
    Token* = RECORD
      kind*, start*, len*, line*, col*: INTEGER
    END;

END Tokens.
