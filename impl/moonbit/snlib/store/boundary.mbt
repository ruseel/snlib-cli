///|
#derive(Eq, Debug)
pub(all) struct Credentials {
  user_id : String
  password : String
}

///|
#derive(FromJson)
struct SessionWire {
  version : Int32
  patron_id : String
  authenticated_at_ms : Double
  remembered : Bool
  status : String
}

///|
#derive(FromJson)
struct CredentialsWire {
  version : Int32
  user_id : String
  password : String
}

///|
/// Write `content` to `path` atomically with owner-only permissions:
/// parent directories are created 0700, the file is written to a
/// temporary sibling created 0600, synced, then renamed over `path`.
async fn secure_write(path : String, content : String) -> Bool {
  try {
    let parts = path.split("/").to_array()
    let mut prefix = if path.has_prefix("/") { "" } else { "." }
    for index, part in parts {
      if index == parts.length() - 1 || part.is_empty() {
        continue
      }
      prefix = prefix + "/" + part.to_owned()
      if !@afs.exists(prefix) {
        @afs.mkdir(prefix, permission=0o700)
      }
    }
    let suffix = match @env.rand(8) {
      Some(bytes) =>
        bytes.to_array().map(byte => byte.to_int().to_string()).join("-")
      None => @env.now().to_string()
    }
    let temporary = "\{path}.tmp.\{suffix}"
    try {
      @afs.write_binary(
        temporary,
        @utf8.encode(content),
        create_mode=CreateNew,
        permission=0o600,
        sync=Full,
      )
      @afs.rename(temporary, path, replace=true)
      true
    } catch {
      _ => {
        @afs.remove(temporary, allow_missing=true) catch {
          _ => ()
        }
        false
      }
    }
  } catch {
    _ => false
  }
}

///|
pub fn config_dir() -> String? {
  match @env.get_env_var("XDG_CONFIG_HOME") {
    Some(path) if path.trim() != "" => Some("\{path}/snlib-cli")
    _ => @env.get_env_var("HOME").map(path => "\{path}/.config/snlib-cli")
  }
}

///|
pub fn session_path() -> String? {
  config_dir().map(path => "\{path}/session.json")
}

///|
pub fn credentials_path() -> String? {
  config_dir().map(path => "\{path}/credentials.json")
}

///|
pub async fn save_session_at(path : String, session : @model.Session) -> Bool {
  let status = match session.status {
    Active => "active"
    Expired => "expired"
    Rejected => "rejected"
  }
  secure_write(
    path,
    Json::object({
      "version": Json::number(1.0, repr="1"),
      "patron_id": Json::string(session.patron_id),
      "authenticated_at_ms": Json::number(
        session.authenticated_at_ms.to_double(),
        repr=session.authenticated_at_ms.to_string(),
      ),
      "remembered": Json::boolean(session.remembered),
      "status": Json::string(status),
    }).stringify(),
  )
}

///|
pub async fn load_session_at(path : String) -> @model.Session? {
  guard @afs.exists(path) else { return None }
  let input = @afs.read_text(path) catch { _ => return None }
  let json = @json.parse(input) catch { _ => return None }
  let decoded : SessionWire? = try @json.from_json(json) catch {
    _ => None
  } noraise {
    wire => Some(wire)
  }
  guard decoded is Some(wire) &&
    (wire.version == 1 || wire.version == 2) &&
    wire.authenticated_at_ms >= 0.0 &&
    wire.authenticated_at_ms < 9007199254740992.0 else {
    return None
  }
  let status = match wire.status {
    "active" => @model.Active
    "expired" => @model.Expired
    "rejected" => @model.Rejected
    _ => return None
  }
  Some({
    patron_id: wire.patron_id,
    authenticated_at_ms: wire.authenticated_at_ms.to_uint64(),
    remembered: wire.remembered,
    status,
  })
}

///|
/// Legacy EDN cookies cannot be represented by this metadata-only store.
/// Retain this compatibility entry point, but never migrate or delete legacy data.
pub async fn load_session_with_legacy_at(
  json_path : String,
  _legacy_path : String,
) -> @model.Session? {
  load_session_at(json_path)
}

///|
pub async fn save_credentials_at(
  path : String,
  credentials : Credentials,
) -> Bool {
  secure_write(
    path,
    Json::object({
      "version": Json::number(1.0, repr="1"),
      "user_id": Json::string(credentials.user_id),
      "password": Json::string(credentials.password),
    }).stringify(),
  )
}

///|
pub async fn save_session(session : @model.Session) -> Bool {
  match session_path() {
    Some(path) => save_session_at(path, session)
    None => false
  }
}

///|
pub async fn save_credentials(credentials : Credentials) -> Bool {
  match credentials_path() {
    Some(path) => save_credentials_at(path, credentials)
    None => false
  }
}

///|
pub async fn load_credentials_at(path : String) -> Credentials? {
  guard @afs.exists(path) else { return None }
  let input = @afs.read_text(path) catch { _ => return None }
  let json = @json.parse(input) catch { _ => return None }
  let decoded : CredentialsWire? = try @json.from_json(json) catch {
    _ => None
  } noraise {
    wire => Some(wire)
  }
  guard decoded is Some(wire) && wire.version == 1 else { return None }
  Some({ user_id: wire.user_id, password: wire.password, })
}

///|
pub async fn load_credentials() -> Credentials? {
  match credentials_path() {
    Some(path) => load_credentials_at(path)
    None => None
  }
}

///|
pub async fn load_session() -> @model.Session? {
  match session_path() {
    Some(path) => load_session_at(path)
    None => None
  }
}
