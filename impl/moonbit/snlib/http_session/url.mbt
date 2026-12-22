///|
priv struct ParsedUrl {
  scheme : String
  host : String
  /// Authority as written (host[:port]), for proxy/no_proxy matching.
  authority : String
  path : String
  query : String
}

///|
fn parse_url(url : String) -> ParsedUrl? {
  let (scheme, rest) = match url.split_once("://") {
    Some((scheme, rest)) => (scheme.to_lower().to_owned(), rest.to_owned())
    None => return None
  }
  if scheme != "http" && scheme != "https" {
    return None
  }
  let mut authority_end = rest.length()
  for index, char in rest {
    if char == '/' || char == '?' || char == '#' {
      authority_end = index
      break
    }
  }
  let authority = rest[0:authority_end].to_owned()
  let tail = rest[authority_end:].to_owned()
  // Strip any userinfo; credentials in URLs are never sent.
  let host_port = match authority.split_once("@") {
    Some((_, after)) => {
      // split_once splits at the first @; use the last one instead.
      let mut last = after
      let mut remaining = after
      while remaining.contains("@") {
        match remaining.split_once("@") {
          Some((_, next)) => {
            last = next
            remaining = next
          }
          None => break
        }
      }
      last
    }
    None => authority
  }
  let host = if host_port.has_prefix("[") {
    match host_port.split_once("]") {
      Some((inside, _)) => inside[1:].to_owned()
      None => return None
    }
  } else {
    match host_port.split_once(":") {
      Some((host, _)) => host.to_owned()
      None => host_port.to_owned()
    }
  }
  if host.is_empty() {
    return None
  }
  let (path, query) = if tail.has_prefix("/") {
    match tail.split_once("?") {
      Some((path, query)) => (path.to_owned(), query.to_owned())
      None => (tail, "")
    }
  } else if tail.has_prefix("?") {
    ("/", tail[1:].to_owned())
  } else {
    ("/", "")
  }
  let path = match path.split_once("#") {
    Some((path, _)) => path.to_owned()
    None => path
  }
  let query = match query.split_once("#") {
    Some((query, _)) => query.to_owned()
    None => query
  }
  Some({
    scheme,
    host: host.to_lower(),
    authority: host_port.to_lower().to_owned(),
    path: if path.is_empty() {
      "/"
    } else {
      path
    },
    query,
  })
}

///|
fn url_string(url : ParsedUrl) -> String {
  let query = if url.query.is_empty() { "" } else { "?" + url.query }
  "\{url.scheme}://\{url.authority}\{url.path}\{query}"
}

///|
/// Remove `.` and `..` segments from an absolute path.
fn normalize_path(path : String) -> String {
  let segments : Array[String] = []
  for segment in path.split("/") {
    if segment == "" || segment == "." {
      continue
    } else if segment == ".." {
      if !segments.is_empty() {
        segments.pop() |> ignore
      }
    } else {
      segments.push(segment.to_owned())
    }
  }
  "/" + segments.join("/")
}

///|
/// Resolve a redirect `Location` against the current URL.
fn resolve_location(current : ParsedUrl, location : String) -> ParsedUrl? {
  let location = location.trim().to_owned()
  if location.is_empty() {
    return None
  }
  if location.contains("://") {
    return parse_url(location)
  }
  if location.has_prefix("//") {
    return parse_url("\{current.scheme}:\{location}")
  }
  if location.has_prefix("/") {
    let (path, query) = match location.split_once("?") {
      Some((path, query)) => (path.to_owned(), query.to_owned())
      None => (location, "")
    }
    return Some({ ..current, path: normalize_path(path), query, })
  }
  if location.has_prefix("?") {
    return Some({ ..current, query: location[1:].to_owned(), })
  }
  let (relative, query) = match location.split_once("?") {
    Some((path, query)) => (path.to_owned(), query.to_owned())
    None => (location, "")
  }
  Some({
    ..current,
    path: normalize_path(default_cookie_path(current.path) + "/" + relative),
    query,
  })
}

///|
fn percent_decode(value : String) -> String {
  let bytes : Array[Byte] = []
  let chars = value.to_array()
  let mut index = 0
  fn hex(char : Char) -> Int32? {
    if char >= '0' && char <= '9' {
      Some(char.to_int() - '0'.to_int())
    } else if char >= 'a' && char <= 'f' {
      Some(char.to_int() - 'a'.to_int() + 10)
    } else if char >= 'A' && char <= 'F' {
      Some(char.to_int() - 'A'.to_int() + 10)
    } else {
      None
    }
  }

  while index < chars.length() {
    if chars[index] == '%' && index + 2 < chars.length() {
      match (hex(chars[index + 1]), hex(chars[index + 2])) {
        (Some(high), Some(low)) => {
          bytes.push((high * 16 + low).to_byte())
          index += 3
          continue
        }
        _ => ()
      }
    }
    for byte in @utf8.encode(chars[index].to_string()) {
      bytes.push(byte)
    }
    index += 1
  }
  @utf8.decode_lossy(Bytes::from_array(bytes))
}

///|
fn no_proxy_matches(host : String, authority : String) -> Bool {
  let raw = match @env.get_env_var("no_proxy") {
    Some(value) => value
    None => @env.get_env_var("NO_PROXY").unwrap_or("")
  }
  for entry in raw.split(",") {
    let entry = entry.trim().to_lower().to_owned()
    if entry.is_empty() {
      continue
    }
    if entry == "*" {
      return true
    }
    let entry = if entry.has_prefix(".") { entry[1:].to_owned() } else { entry }
    if entry == host || entry == authority {
      return true
    }
    // Suffix match only when the entry has no port.
    if !entry.contains(":") && host.has_suffix(".\{entry}") {
      return true
    }
  }
  false
}

///|
/// Proxy from the environment, following the libcurl/curl conventions:
/// `https_proxy`/`HTTPS_PROXY` for HTTPS, `http_proxy`/`HTTP_PROXY` for
/// HTTP (lowercase wins), bypassed by `no_proxy`/`NO_PROXY`.
fn env_proxy(url : ParsedUrl) -> @http.Proxy? {
  if no_proxy_matches(url.host, url.authority) {
    return None
  }
  let raw = if url.scheme == "https" {
    match @env.get_env_var("https_proxy") {
      Some(value) => Some(value)
      None => @env.get_env_var("HTTPS_PROXY")
    }
  } else {
    match @env.get_env_var("http_proxy") {
      Some(value) => Some(value)
      None => @env.get_env_var("HTTP_PROXY")
    }
  }
  let raw = match raw {
    Some(value) if !value.trim().is_empty() => value.trim().to_owned()
    _ => return None
  }
  let with_scheme = if raw.contains("://") { raw } else { "http://" + raw }
  let parsed = match parse_url(with_scheme) {
    Some(parsed) => parsed
    None => return None
  }
  // Extract userinfo, if any, from the original authority.
  let authority = with_scheme
    .split_once("://")
    .map(pair => pair.1.to_owned())
    .unwrap_or("")
    .split("/")
    .to_array()[0]
  let (username, password) = match authority.split_once("@") {
    Some((userinfo, _)) => {
      // Userinfo ends at the last @; passwords may contain encoded @ only.
      let mut info = userinfo.to_owned()
      let mut rest = authority.to_owned()
      while rest.contains("@") {
        match rest.split_once("@") {
          Some((before, after)) => {
            info = before.to_owned()
            rest = after.to_owned()
          }
          None => break
        }
      }
      match info.split_once(":") {
        Some((user, pass)) =>
          (
            Some(percent_decode(user.to_owned())),
            Some(percent_decode(pass.to_owned())),
          )
        None => (Some(percent_decode(info)), None)
      }
    }
    None => (None, None)
  }
  let username = username.map(value => value[:])
  let password = password.map(value => value[:])
  Some(@http.Proxy("http://\{parsed.authority}", username?, password?))
}
