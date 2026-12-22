///|
test "query encoding uses UTF-8 and preserves repeated and empty values" {
  let request : @remote.HttpRequest = {
    verb: Get,
    base_url: "https://example.test",
    path: "/search",
    query: {
      "keyword": ["삼국지 & +/?#"],
      "library": ["MG", "MB"],
      "empty": [""],
    },
    headers: {},
  }
  assert_eq(
    request_url(request, request.base_url),
    "https://example.test/search?empty=&keyword=%EC%82%BC%EA%B5%AD%EC%A7%80%20%26%20%2B%2F%3F%23&library=MG&library=MB",
  )
  assert_eq(percent_encode("AZaz09-._~"), "AZaz09-._~")
}

///|
test "empty query has no question mark" {
  let request : @remote.HttpRequest = {
    verb: Get,
    base_url: "https://example.test",
    path: "/search",
    query: {},
    headers: {},
  }
  assert_eq(
    request_url(request, request.base_url),
    "https://example.test/search",
  )
}

///|
test "credentials require HTTPS except literal loopback test servers" {
  assert_true(login_url_allowed("https://snlib.go.kr"))
  assert_true(login_url_allowed("http://127.0.0.1:1234"))
  assert_true(login_url_allowed("http://localhost:1234"))
  assert_false(login_url_allowed("http://snlib.go.kr"))
  assert_false(login_url_allowed("http://localhost.example.invalid"))
  assert_false(login_url_allowed("http://127.0.0.1:1234@example.invalid"))
  assert_false(login_url_allowed("file:///etc/passwd"))
}

///|
test "header injection is rejected" {
  for
    headers in [
      { "X-Test": "value\r\nInjected: true" },
      { "Bad\nName": "value" },
      { "Bad:Name": "value" },
      { "X-Test": "value\u0000hidden" },
    ] {
    let rejected = try {
      ignore(header_block(headers))
      false
    } catch {
      @remote.Failed(_) => true
    }
    assert_true(rejected)
  }
  assert_eq(header_block({ "User-Agent": "snlib" }), "User-Agent: snlib")
}

///|
test "netscape cookie records round trip and match rules" {
  let cookie = parse_cookie_record(
    "#HttpOnly_.snlib.go.kr\tTRUE\t/intro\tTRUE\t1893456000\tAUTH\txyz",
  ).unwrap()
  assert_true(cookie.http_only)
  assert_eq(cookie.domain, "snlib.go.kr")
  assert_eq(
    cookie_record(cookie),
    "#HttpOnly_.snlib.go.kr\tTRUE\t/intro\tTRUE\t1893456000\tAUTH\txyz",
  )
  assert_true(cookie_sendable(cookie, "https", "snlib.go.kr", "/intro/x", 100))
  assert_true(
    cookie_sendable(cookie, "https", "www.snlib.go.kr", "/intro", 100),
  )
  assert_false(cookie_sendable(cookie, "http", "snlib.go.kr", "/intro/x", 100))
  assert_false(
    cookie_sendable(cookie, "https", "snlib.go.kr", "/introduction", 100),
  )
  assert_false(
    cookie_sendable(cookie, "https", "example.invalid", "/intro/x", 100),
  )
  assert_false(
    cookie_sendable(cookie, "https", "snlib.go.kr", "/intro/x", 1893456000),
  )
  assert_true(parse_cookie_record("not a cookie") is None)
}

///|
test "set-cookie domain, path, expiry and deletion rules" {
  let jar : Array[Cookie] = []
  jar_store(
    jar,
    @http.Cookie("A", "1", path="/intro", http_only=true),
    "snlib.go.kr",
    "/intro/memberLogin.do",
    1000,
  )
  jar_store(
    jar,
    @http.Cookie("B", "2", domain="example.invalid"),
    "snlib.go.kr",
    "/intro/memberLogin.do",
    1000,
  )
  jar_store(
    jar,
    @http.Cookie("C", "3", domain=".snlib.go.kr", max_age=60L),
    "www.snlib.go.kr",
    "/intro/memberLogin.do",
    1000,
  )
  assert_eq(jar.length(), 2)
  assert_eq(
    jar_header(jar, "https", "snlib.go.kr", "/intro/x", 1000),
    Some("A=1; C=3"),
  )
  assert_eq(
    jar_header(jar, "https", "snlib.go.kr", "/intro/x", 2000),
    Some("A=1"),
  )
  jar_store(
    jar,
    @http.Cookie("A", "", path="/intro", max_age=0L),
    "snlib.go.kr",
    "/intro/memberLogin.do",
    1000,
  )
  assert_eq(jar.length(), 1)
  assert_eq(parse_http_date("Wed, 21 Oct 2015 07:28:00 GMT"), Some(1445412480L))
  assert_eq(parse_http_date("Thu, 01-Jan-1970 00:00:00 GMT"), Some(0L))
}

///|
test "url parsing and redirect resolution" {
  let current = parse_url("https://snlib.go.kr/intro/a/b.do?x=1").unwrap()
  assert_eq(current.host, "snlib.go.kr")
  assert_eq(current.path, "/intro/a/b.do")
  assert_eq(
    resolve_location(current, "/intro/c.do").map(url_string),
    Some("https://snlib.go.kr/intro/c.do"),
  )
  assert_eq(
    resolve_location(current, "../c.do?y=2").map(url_string),
    Some("https://snlib.go.kr/intro/c.do?y=2"),
  )
  assert_eq(
    resolve_location(current, "//example.invalid/x").map(url_string),
    Some("https://example.invalid/x"),
  )
  assert_eq(
    resolve_location(current, "?z=3").map(url_string),
    Some("https://snlib.go.kr/intro/a/b.do?z=3"),
  )
  assert_true(parse_url("file:///etc/passwd") is None)
  assert_eq(percent_decode("user%40name%3Apass"), "user@name:pass")
}
