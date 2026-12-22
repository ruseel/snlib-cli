///|
#derive(Eq, Debug)
pub(all) struct LoginInput {
  user_id : String
  password : String
}

///|
#derive(Eq, Debug)
pub(all) struct SearchBooksInput {
  keyword : String
  manage_codes : Array[String]
  page : Int32
  per_page : Int32
  sort : String
  order : String
}

///|
pub fn search_books_input(
  keyword : String,
  manage_codes~ : Array[String] = [],
  page~ : Int32 = 1,
  per_page~ : Int32 = 10,
  sort~ : String = "SIMILAR",
  order~ : String = "DESC",
) -> SearchBooksInput {
  { keyword, manage_codes, page, per_page, sort, order, }
}

///|
#derive(Eq, Debug)
pub(all) struct LoanStatusInput {
  include_history : Bool
}

///|
pub fn loan_status_input(include_history~ : Bool = false) -> LoanStatusInput {
  { include_history, }
}

///|
#derive(Eq, Debug)
pub(all) struct InterloanRequestInput {
  manage_code : String
  reg_no : String
  apl_lib_code : String
  give_lib_code : String?
  user_key : String?
  appendix_apply_yn : String
  submit : Bool
}

///|
pub fn interloan_request_input(
  manage_code : String,
  reg_no : String,
  apl_lib_code : String,
  give_lib_code? : String,
  user_key? : String,
  appendix_apply_yn~ : String = "N",
  submit~ : Bool = false,
) -> InterloanRequestInput {
  {
    manage_code,
    reg_no,
    apl_lib_code,
    give_lib_code,
    user_key,
    appendix_apply_yn,
    submit,
  }
}

///|
#derive(Eq, Debug)
pub(all) struct HopeBookRequestInput {
  manage_code : String?
  request : Map[String, String]
  submit : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct HopeBookDetailInput {
  rec_key : String
}

///|
#derive(Eq, Debug)
pub(all) struct BasketListInput {
  group_key : String?
}

///|
#derive(Eq, Debug)
pub(all) enum CommandInput {
  Login(LoginInput)
  SearchBooks(SearchBooksInput)
  LoanStatus(LoanStatusInput)
  HopeBookRequest(HopeBookRequestInput)
  InterloanRequest(InterloanRequestInput)
  MyInfo
  LoanHistory
  ReservationStatus
  InterloanStatus
  HopeBookList
  HopeBookDetail(HopeBookDetailInput)
  BasketList(BasketListInput)
}
