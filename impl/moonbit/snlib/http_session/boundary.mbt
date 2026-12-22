///|
pub(all) struct Exchange {
  response : @remote.HttpResponse
  cookies : Array[String]
}

///|
fn percent_encode(value : String) -> String {
  let hex : Array[Char] = [
    '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'A', 'B', 'C', 'D', 'E', 'F',
  ]
  let result = StringBuilder()
  for byte in @utf8.encode(value) {
    let value = byte.to_int()
    if (value >= 65 && value <= 90) ||
      (value >= 97 && value <= 122) ||
      (value >= 48 && value <= 57) ||
      value == 45 ||
      value == 46 ||
      value == 95 ||
      value == 126 {
      result.write_char(value.unsafe_to_char())
    } else {
      result.write_char('%')
      result.write_char(hex[value / 16])
      result.write_char(hex[value % 16])
    }
  }
  result.to_string()
}

///|
fn request_url(request : @remote.HttpRequest, base_url : String) -> String {
  let query : Array[String] = []
  let entries = request.query.to_array()
  entries.sort_by((a, b) => a.0.compare(b.0))
  for entry in entries {
    let (key, values) = entry
    for value in values {
      query.push("\{percent_encode(key)}=\{percent_encode(value)}")
    }
  }
  let separator = if query.is_empty() { "" } else { "?" }
  "\{base_url}\{request.path}\{separator}\{query.join("&")}"
}

///|
fn header_block(
  headers : Map[String, String],
) -> String raise @remote.TransportError {
  let lines : Array[String] = []
  for name, value in headers {
    if name.is_empty() ||
      name.contains(":") ||
      name.contains("\r") ||
      name.contains("\n") ||
      name.contains("\u0000") ||
      value.contains("\r") ||
      value.contains("\n") ||
      value.contains("\u0000") {
      raise @remote.Failed("Invalid HTTP header.")
    }
    lines.push("\{name}: \{value}")
  }
  lines.join("\n")
}

///|
fn login_url_allowed(base : String) -> Bool {
  if base.has_prefix("https://") {
    return true
  }
  guard base.split_once("http://") is Some(("", rest)) else { return false }
  let authority = rest.split("/").to_array()[0]
  !authority.contains("@") &&
  (
    authority == "127.0.0.1" ||
    authority.has_prefix("127.0.0.1:") ||
    authority == "localhost" ||
    authority.has_prefix("localhost:")
  )
}

///|
let max_body_bytes : Int32 = 8 * 1024 * 1024

///|
let max_cookie_bytes : Int32 = 65536

///|
let max_redirects : Int32 = 5

///|
let request_timeout_ms : Int32 = 30000

///|
// Stateless public discovery. Session-aware commands use exchange instead.
pub async fn send(
  request : @remote.HttpRequest,
  base_url? : String,
) -> @remote.HttpResponse raise @remote.TransportError {
  exchange(request, [], base_url?).response
}

///|
priv struct RawResponse {
  status : Int32
  location : String?
  set_cookies : Array[@http.Cookie]
  body : String
}

///|
async fn perform_once(
  verb : @http.RequestMethod,
  url : ParsedUrl,
  headers : @http.Headers,
  form : String,
) -> RawResponse raise @remote.TransportError {
  let proxy = env_proxy(url)
  let conn = @http.request_stream(verb, url_string(url), headers~, proxy?) catch {
    error => raise @remote.Failed("HTTP request failed: \{error}")
  }
  defer conn.close()
  try {
    if verb is Post {
      conn.write(@utf8.encode(form))
    }
    let response = conn.end_request()
    let chunks : Array[Bytes] = []
    let mut total = 0
    while true {
      match conn.read() {
        Some(chunk) => {
          total += chunk.length()
          if total > max_body_bytes {
            raise @remote.Failed("HTTP response exceeds 8 MiB limit.")
          }
          chunks.push(chunk)
        }
        None => break
      }
    }
    let bytes : Array[Byte] = []
    for chunk in chunks {
      for byte in chunk {
        bytes.push(byte)
      }
    }
    {
      status: response.code,
      location: response.headers.get("Location"),
      set_cookies: response.cookies,
      body: @utf8.decode_lossy(Bytes::from_array(bytes)),
    }
  } catch {
    @remote.Failed(message) => raise @remote.Failed(message)
    error => raise @remote.Failed("HTTP request failed: \{error}")
  }
}

///|
async fn exchange_inner(
  request : @remote.HttpRequest,
  cookies : Array[String],
  base : String,
) -> Exchange raise @remote.TransportError {
  let (is_post, form) = match request.verb {
    Get => (false, "")
    Post(fields) => {
      if !login_url_allowed(base) {
        raise @remote.Failed(
          "Form POSTs require HTTPS outside loopback test servers.",
        )
      }
      let parts = fields
        .to_array()
        .map(entry => {
          let (name, value) = entry
          "\{percent_encode(name)}=\{percent_encode(value)}"
        })
      (true, parts.join("&"))
    }
  }
  // Validate headers exactly as before (also rejects injection).
  ignore(header_block(request.headers))
  let jar : Array[Cookie] = []
  for line in cookies {
    if line.contains("\n") || line.contains("\r") || line.contains("\u0000") {
      raise @remote.Failed("Invalid session cookie record.")
    }
    match parse_cookie_record(line) {
      Some(cookie) => jar.push(cookie)
      None => raise @remote.Failed("Invalid session cookie record.")
    }
  }
  let mut url = match parse_url(request_url(request, base)) {
    Some(url) => url
    None => raise @remote.Failed("HTTP base URL must use http:// or https://.")
  }
  let mut redirects = 0
  while true {
    let now_seconds = (@env.now() / 1000).reinterpret_as_int64()
    let headers : @http.Headers = Map([])
    for name, value in request.headers {
      headers[name] = value
    }
    if is_post {
      if !headers.contains("Content-Type") {
        headers["Content-Type"] = "application/x-www-form-urlencoded"
      }
      headers["Content-Length"] = @utf8.encode(form).length().to_string()
    }
    match jar_header(jar, url.scheme, url.host, url.path, now_seconds) {
      Some(cookie_header) => headers["Cookie"] = cookie_header
      None => ()
    }
    let verb = if is_post { @http.Post } else { @http.Get }
    let raw = perform_once(verb, url, headers, form)
    for set_cookie in raw.set_cookies {
      jar_store(jar, set_cookie, url.host, url.path, now_seconds)
    }
    let is_redirect = raw.status == 301 ||
      raw.status == 302 ||
      raw.status == 303 ||
      raw.status == 307 ||
      raw.status == 308
    // POST redirects are never followed: credentials must not be replayed.
    if is_post || !is_redirect || raw.location is None {
      let exported = jar
        .filter(cookie => cookie.expires == 0 || cookie.expires > now_seconds)
        .map(cookie_record)
      if @utf8.encode(exported.join("\n")).length() > max_cookie_bytes {
        raise @remote.Failed("Session cookies exceed 64 KiB limit.")
      }
      return {
        response: { status: raw.status, body: raw.body, },
        cookies: exported,
      }
    }
    if redirects >= max_redirects {
      raise @remote.Failed("Too many HTTP redirects.")
    }
    let next = match resolve_location(url, raw.location.unwrap()) {
      Some(next) => next
      None => raise @remote.Failed("Invalid HTTP redirect location.")
    }
    if url.scheme == "https" && next.scheme != "https" {
      raise @remote.Failed("HTTP redirect would downgrade HTTPS.")
    }
    url = next
    redirects += 1
  }
  abort("unreachable")
}

///|
/// Session-aware HTTP exchange. Cookie domain/path/expiry/Secure rules,
/// GET redirects, proxy environment variables and the response size cap
/// are implemented here on top of `moonbitlang/core/async/http`, so the
/// same code runs natively and as Wasm under moonx/moonrun.
pub async fn exchange(
  request : @remote.HttpRequest,
  cookies : Array[String],
  base_url? : String,
) -> Exchange raise @remote.TransportError {
  let base = match base_url {
    Some(value) => value.trim_end(chars="/").to_owned()
    None => request.base_url.trim_end(chars="/").to_owned()
  }
  if !(base.has_prefix("https://") || base.has_prefix("http://")) ||
    base.contains("\u0000") ||
    request.path.contains("\u0000") {
    raise @remote.Failed("HTTP base URL must use http:// or https://.")
  }
  if @utf8.encode(cookies.join("\n")).length() > max_cookie_bytes {
    raise @remote.Failed("Session cookies exceed 64 KiB limit.")
  }
  let result : Result[Exchange, String]? = @async.with_timeout_opt(
    request_timeout_ms,
    () => {
      Ok(exchange_inner(request, cookies, base)) catch {
        @remote.Failed(message) => Err(message)
      }
    },
  ) catch {
    _ => raise @remote.Failed("HTTP request failed.")
  }
  match result {
    Some(Ok(exchange)) => exchange
    Some(Err(message)) => raise @remote.Failed(message)
    None => raise @remote.Failed("HTTP request timed out.")
  }
}
