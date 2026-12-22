///|
/// One cookie in the session jar. The persisted form is the Netscape
/// cookie-file line libcurl used to export, so sessions saved by the
/// native build keep working:
/// `domain \t include-subdomains \t path \t secure \t expiry \t name \t value`
/// with an optional `#HttpOnly_` prefix on the domain.
priv struct Cookie {
  domain : String
  include_subdomains : Bool
  path : String
  secure : Bool
  /// Unix seconds; 0 means a session cookie.
  expires : Int64
  name : String
  value : String
  http_only : Bool
}

///|
fn parse_int64(value : String) -> Int64? {
  let text = value.trim()
  if text.is_empty() {
    return None
  }
  let mut result : Int64 = 0
  let mut negative = false
  let mut seen_digit = false
  for index, char in text {
    if index == 0 && char == '-' {
      negative = true
      continue
    }
    if char < '0' || char > '9' {
      return None
    }
    seen_digit = true
    result = result * 10 + (char.to_int() - '0'.to_int()).to_int64()
  }
  if !seen_digit {
    return None
  }
  Some(if negative { -result } else { result })
}

///|
fn parse_cookie_record(line : String) -> Cookie? {
  let (http_only, rest) = if line.has_prefix("#HttpOnly_") {
    (true, line[10:].to_owned())
  } else {
    (false, line)
  }
  let fields = rest.split("\t").to_array()
  if fields.length() != 7 {
    return None
  }
  let domain = fields[0].trim().to_lower().to_owned()
  let path = fields[2].trim().to_owned()
  let name = fields[5].trim().to_owned()
  if domain.is_empty() || name.is_empty() {
    return None
  }
  Some({
    domain: if domain.has_prefix(".") {
      domain[1:].to_owned()
    } else {
      domain
    },
    include_subdomains: fields[1].trim().to_lower() == "true",
    path: if path.has_prefix("/") {
      path
    } else {
      "/"
    },
    secure: fields[3].trim().to_lower() == "true",
    expires: parse_int64(fields[4].to_owned()).unwrap_or(0),
    name,
    value: fields[6].to_owned(),
    http_only,
  })
}

///|
fn cookie_record(cookie : Cookie) -> String {
  let prefix = if cookie.http_only { "#HttpOnly_" } else { "" }
  let domain = if cookie.include_subdomains {
    ".\{cookie.domain}"
  } else {
    cookie.domain
  }
  let include_flag = if cookie.include_subdomains { "TRUE" } else { "FALSE" }
  let secure = if cookie.secure { "TRUE" } else { "FALSE" }
  "\{prefix}\{domain}\t\{include_flag}\t\{cookie.path}\t\{secure}\t\{cookie.expires}\t\{cookie.name}\t\{cookie.value}"
}

///|
fn domain_matches(host : String, cookie : Cookie) -> Bool {
  host == cookie.domain ||
  (cookie.include_subdomains && host.has_suffix(".\{cookie.domain}"))
}

///|
fn path_matches(request_path : String, cookie_path : String) -> Bool {
  if request_path == cookie_path {
    return true
  }
  if !request_path.has_prefix(cookie_path) {
    return false
  }
  cookie_path.has_suffix("/") ||
  request_path[cookie_path.length():].has_prefix("/")
}

///|
fn cookie_sendable(
  cookie : Cookie,
  scheme : String,
  host : String,
  path : String,
  now_seconds : Int64,
) -> Bool {
  domain_matches(host, cookie) &&
  path_matches(path, cookie.path) &&
  (!cookie.secure || scheme == "https") &&
  (cookie.expires == 0 || cookie.expires > now_seconds)
}

///|
/// Days since 1970-01-01 for a civil date (Howard Hinnant's algorithm).
fn days_from_civil(year : Int64, month : Int64, day : Int64) -> Int64 {
  let y = if month <= 2 { year - 1 } else { year }
  let era : Int64 = (if y >= 0 { y } else { y - 399 }) / 400
  let yoe : Int64 = y - era * 400
  let mp : Int64 = (month + 9) % 12
  let doy : Int64 = (153 * mp + 2) / 5 + day - 1
  let doe : Int64 = yoe * 365 + yoe / 4 - yoe / 100 + doy
  era * 146097 + doe - 719468
}

///|
/// Parse an HTTP-date such as `Wed, 21 Oct 2015 07:28:00 GMT`.
fn parse_http_date(value : String) -> Int64? {
  let months : Map[String, Int64] = {
    "jan": 1,
    "feb": 2,
    "mar": 3,
    "apr": 4,
    "may": 5,
    "jun": 6,
    "jul": 7,
    "aug": 8,
    "sep": 9,
    "oct": 10,
    "nov": 11,
    "dec": 12,
  }
  let mut day : Int64? = None
  let mut month : Int64? = None
  let mut year : Int64? = None
  let mut seconds : Int64 = 0
  for token in value.replace_all(old="-", new=" ").split(" ") {
    let text = token.trim().trim_end(chars=",").to_owned()
    if text.is_empty() {
      continue
    }
    if months.contains(text[0:3].to_lower().to_owned()) && text.length() >= 3 {
      month = months.get(text[0:3].to_lower().to_owned())
    } else if text.contains(":") {
      let parts = text.split(":").to_array()
      if parts.length() == 3 {
        let h = parse_int64(parts[0].to_owned()).unwrap_or(0)
        let m = parse_int64(parts[1].to_owned()).unwrap_or(0)
        let s = parse_int64(parts[2].to_owned()).unwrap_or(0)
        seconds = h * 3600 + m * 60 + s
      }
    } else if parse_int64(text) is Some(number) {
      if number > 31 && year is None {
        year = Some(
          if number < 100 {
            if number >= 70 {
              1900 + number
            } else {
              2000 + number
            }
          } else {
            number
          },
        )
      } else if day is None {
        day = Some(number)
      }
    }
  }
  match (day, month, year) {
    (Some(d), Some(m), Some(y)) =>
      Some(days_from_civil(y, m, d) * 86400 + seconds)
    _ => None
  }
}

///|
fn default_cookie_path(request_path : String) -> String {
  let mut last_slash = -1
  for index, char in request_path {
    if char == '/' {
      last_slash = index
    }
  }
  if last_slash <= 0 {
    "/"
  } else {
    request_path[0:last_slash].to_owned()
  }
}

///|
/// Apply one `Set-Cookie` (already parsed by core http) to the jar.
fn jar_store(
  jar : Array[Cookie],
  set_cookie : @http.Cookie,
  host : String,
  request_path : String,
  now_seconds : Int64,
) -> Unit {
  let (domain, include_subdomains) = match set_cookie.domain {
    Some(raw) => {
      let domain = raw.trim().to_lower().to_owned()
      let domain = if domain.has_prefix(".") {
        domain[1:].to_owned()
      } else {
        domain
      }
      // A server may only set cookies for its own domain or a parent.
      if domain.is_empty() || !(host == domain || host.has_suffix(".\{domain}")) {
        return
      }
      (domain, true)
    }
    None => (host, false)
  }
  let path = match set_cookie.path {
    Some(value) if value.has_prefix("/") => value
    _ => default_cookie_path(request_path)
  }
  let expires = match set_cookie.max_age {
    Some(max_age) => now_seconds + max_age
    None =>
      match set_cookie.expires_raw {
        Some(raw) => parse_http_date(raw).unwrap_or(0)
        None => 0
      }
  }
  let mut index = jar.length() - 1
  while index >= 0 {
    let existing = jar[index]
    if existing.name == set_cookie.name &&
      existing.domain == domain &&
      existing.path == path {
      jar.remove(index) |> ignore
    }
    index -= 1
  }
  if set_cookie.max_age is Some(max_age) && max_age <= 0 {
    return
  }
  if expires != 0 && expires <= now_seconds {
    return
  }
  jar.push({
    domain,
    include_subdomains,
    path,
    secure: set_cookie.secure,
    expires,
    name: set_cookie.name,
    value: set_cookie.value,
    http_only: set_cookie.http_only,
  })
}

///|
fn jar_header(
  jar : Array[Cookie],
  scheme : String,
  host : String,
  path : String,
  now_seconds : Int64,
) -> String? {
  let pairs : Array[String] = []
  for cookie in jar {
    if cookie_sendable(cookie, scheme, host, path, now_seconds) {
      pairs.push("\{cookie.name}=\{cookie.value}")
    }
  }
  if pairs.is_empty() {
    None
  } else {
    Some(pairs.join("; "))
  }
}
