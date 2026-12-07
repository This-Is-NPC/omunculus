import QtQuick
import Quickshell
import Quickshell.Io

// HTTP requests to the server's local sockets or remote HTTP/HTTPS endpoints,
// each through a curl process.
QtObject {
  id: root

  // Why a request failed, for a request given no `failed` of its own.
  signal refused(string reason)

  function key() {
    let value = ""
    for (let i = 0; i < 32; i++)
      value += Math.floor(Math.random() * 16).toString(16)
    return value
  }

  // The socket path or HTTP(S) base URL of `target` (a string or endpoint object).
  function targetAddress(target) {
    if (target && typeof target === "object")
      return String(target.url || target.socket || "")
    return String(target || "")
  }

  // Whether `target` (a socket path, URL string, or endpoint object) is an HTTP/HTTPS endpoint.
  function isHttpTarget(target) {
    const addr = targetAddress(target)
    return addr.startsWith("http://") || addr.startsWith("https://")
  }

  function baseUrl(target) {
    const addr = targetAddress(target)
    return isHttpTarget(addr) ? addr.replace(/\/+$/, "") : "http://localhost"
  }

  // Bearer token for `target`, checking an explicit `token` argument, an
  // endpoint object's `token`, or OMUNCULUS_TOKEN for HTTP/HTTPS targets.
  function targetToken(target, token) {
    if (token !== undefined && token !== null && String(token) !== "")
      return String(token)
    if (target && typeof target === "object" && target.token)
      return String(target.token)
    if (isHttpTarget(target))
      return Quickshell.env("OMUNCULUS_TOKEN") || ""
    return ""
  }

  // One request to the socket or HTTP(S) endpoint `on`; `done` gets the
  // decoded JSON of a 2xx answer, and `failed`, when given, the reason of any
  // other outcome.
  function call(on, method, path, body, idempotent, done, failed, token) {
    const addr = targetAddress(on)
    const args = ["curl", "-sS"]
    if (!isHttpTarget(addr))
      args.push("--unix-socket", addr)
    args.push("-X", method, "-H", "accept: application/json")
    const auth = targetToken(on, token)
    if (auth !== "")
      args.push("-H", "Authorization: Bearer " + auth)
    if (body !== null && body !== undefined)
      args.push("-H", "content-type: application/json", "--data-binary", JSON.stringify(body))
    if (idempotent)
      args.push("-H", "Idempotency-Key: " + key())
    args.push("-w", "\n%{http_code}", baseUrl(addr) + path)
    run(args, addr, done, failed)
  }

  // Runs the tool `name` with `args` on the endpoint `on`, as the local user;
  // `done` gets its output, and `failed`, when given, why it failed.
  function command(on, name, args, done, failed, token) {
    call(on, "POST", "/v1/call", { name: name, args: args }, false, data => done(data.output), failed, token)
  }

  // What a job would do, as the server works it out: its next fires and the
  // cost of one. `request` is what Jobs.previewOf gives for a schedule, a zone
  // and a target. The one way both apps ask, so a proposal reads the same in each.
  function previewJob(on, project, request, done, failed, token) {
    call(on, "POST", "/v1/projects/" + encodeURIComponent(project) + "/jobs/preview", request, true, done, failed, token)
  }

  // The setup of the project `project` on the endpoint `on`, as
  // GET /v1/projects/{id}/config?whole=true gives it.
  function setup(on, project, done, failed, token) {
    call(on, "GET", "/v1/projects/" + encodeURIComponent(project) + "/config?whole=true", null, false, done, failed, token)
  }

  // Delivers an ephemeral secret value or omapass account reference for a
  // pending `secret_input` request. Never logs `payload`.
  function provideSecret(socket, projectId, requestId, payload, onOk, onErr, token) {
    const path = "/v1/projects/" + encodeURIComponent(projectId)
      + "/requests/" + encodeURIComponent(requestId) + "/secret"
    call(socket, "POST", path, payload || {}, true, onOk, onErr, token)
  }

  // Runs `command`, which prints an answer and its status as curl -w does
  // above, and reads it as `call` does.
  function run(command, on, done, failed) {
    request.createObject(root, { command: command, on: targetAddress(on), done: done, failed: failed || null })
  }

  // A POST of `body` as `call` makes it, with the files at the paths `files`
  // lists attached when there are any, through post-with-files on Unix sockets
  // or direct curl for HTTP(S) endpoints.
  function post(on, path, body, files, done, failed, token) {
    if (!files || files.length === 0)
      return call(on, "POST", path, body, true, done, failed, token)
    const addr = targetAddress(on)
    if (!isHttpTarget(addr)) {
      run([script("post-with-files"), addr, path, key(), JSON.stringify(body)].concat(files), addr, done, failed)
      return
    }
    const auth = targetToken(on, token)
    const url = baseUrl(addr) + path
    const helper = "set -euo pipefail; url=$1; idem=$2; json=$3; auth=$4; shift 4; " +
      "tmp=$(mktemp); trap 'rm -f \"$tmp\" \"$tmp.next\"' EXIT; printf '%s' \"$json\" > \"$tmp\"; " +
      "for f in \"$@\"; do jq --arg name \"$(basename \"$f\")\" --arg type \"$(file --mime-type -b \"$f\")\" " +
      "--rawfile data <(base64 -w0 \"$f\") '.attachments += [{name: $name, media_type: $type, data: $data}]' \"$tmp\" > \"$tmp.next\"; mv \"$tmp.next\" \"$tmp\"; done; " +
      "hdr=(); if [[ -n $auth ]]; then hdr=(-H \"Authorization: Bearer $auth\"); fi; " +
      "curl -sS -X POST -H 'accept: application/json' -H 'content-type: application/json' -H \"Idempotency-Key: $idem\" \"${hdr[@]}\" --data-binary @\"$tmp\" -w '\\n%{http_code}' \"$url\""
    run(["bash", "-c", helper, "_", url, key(), JSON.stringify(body), auth].concat(files), addr, done, failed)
  }

  // Saves the file attached in a conversation that `path` answers on the
  // endpoint `on` to the downloads directory and opens it, through
  // open-attachment on Unix sockets or curl on HTTP(S) endpoints.
  function openAttachment(on, path, file, token) {
    const addr = targetAddress(on)
    if (!isHttpTarget(addr)) {
      Quickshell.execDetached([script("open-attachment"), addr, path, file.name, file.sha256])
      return
    }
    const auth = targetToken(on, token)
    const url = baseUrl(addr) + path
    const helper = "set -euo pipefail; url=$1; name=$2; sha=$3; auth=$4; " +
      "dir=$(xdg-user-dir DOWNLOAD 2>/dev/null || printf '%s/Downloads' \"$HOME\"); mkdir -p \"$dir\"; out=\"$dir/$name\"; " +
      "if [[ -e $out ]] && [[ $(sha256sum \"$out\" | cut -d' ' -f1) != \"$sha\" ]]; then out=\"$dir/${sha:0:8}-$name\"; fi; " +
      "hdr=(); if [[ -n $auth ]]; then hdr=(-H \"Authorization: Bearer $auth\"); fi; " +
      "curl -sS --fail \"${hdr[@]}\" -o \"$out\" \"$url\"; exec xdg-open \"$out\""
    Quickshell.execDetached(["bash", "-c", helper, "_", url, file.name, file.sha256, auth])
  }

  // The path of a script beside this file.
  function script(name) {
    return decodeURIComponent(String(Qt.resolvedUrl(name)).replace(/^file:\/\//, ""))
  }

  // Saves what `path` answers on the endpoint `on` into `file`; `done` gets
  // the file once it holds a 2xx answer, and nothing is said otherwise.
  function fetch(on, path, file, done, token) {
    const addr = targetAddress(on)
    const args = ["curl", "-sS"]
    if (!isHttpTarget(addr))
      args.push("--unix-socket", addr)
    const auth = targetToken(on, token)
    if (auth !== "")
      args.push("-H", "Authorization: Bearer " + auth)
    args.push("--create-dirs", "-o", file, "-w", "%{http_code}", baseUrl(addr) + path)
    download.createObject(root, { command: args, file: file, done: done })
  }

  property Component download: Component {
    Process {
      id: saving
      property string file
      property var done: null
      running: true
      stdout: StdioCollector {
        onStreamFinished: {
          const status = parseInt(text)
          if (status >= 200 && status < 300)
            saving.done(saving.file)
          Qt.callLater(() => saving.destroy())
        }
      }
    }
  }

  property Component request: Component {
    Process {
      id: process
      property string on
      property var done: null
      property var failed: null
      running: true
      stdout: StdioCollector {
        onStreamFinished: {
          const split = text.lastIndexOf("\n")
          const status = parseInt(text.slice(split + 1))
          const payload = text.slice(0, split)
          if (status >= 200 && status < 300) {
            if (process.done)
              process.done(payload === "" ? {} : JSON.parse(payload))
          } else {
            let reason = "the server does not answer on " + process.on
            try {
              const error = JSON.parse(payload)
              reason = error.message || error.error
            } catch (e) {}
            if (process.failed)
              process.failed(reason)
            else
              root.refused(reason)
          }
          Qt.callLater(() => process.destroy())
        }
      }
    }
  }
}
