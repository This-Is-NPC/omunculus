import QtQuick

// ConflictsClient inspects and resolves worktree merge conflicts, triggers
// batch worktree merges, and initiates OAuth 2.0 Device Authorization sessions
// through the server's /v1 endpoints over Unix sockets or HTTP(S).
QtObject {
  id: root

  // Optional shared Http transport; falls back to an internal instance.
  property var http: null
  readonly property Http ownedHttp: Http {}
  readonly property Http transport: http || ownedHttp
  // Optional default Bearer token for remote HTTP/HTTPS endpoints.
  property string token: ""

  // Latest GET /v1/projects/:id/works/:work_id/conflicts report.
  property var conflictData: null
  property bool busy: false
  property string error: ""

  signal inspected(var report)
  signal resolved(var result)
  signal batchMerged(var result)
  signal deviceAuthStarted(var session)

  function inspect(endpoint, projectId, workId, cb) {
    if (!endpoint || !projectId || !workId) {
      const reason = "missing endpoint, project or work"
      error = reason
      if (cb)
        cb(false, reason)
      return
    }
    busy = true
    error = ""
    const path = "/v1/projects/" + encodeURIComponent(projectId) + "/works/" + encodeURIComponent(workId) + "/conflicts"
    transport.call(endpoint, "GET", path, null, false, payload => {
      conflictData = payload
      busy = false
      error = ""
      inspected(payload)
      if (cb)
        cb(true, payload)
    }, reason => {
      busy = false
      error = String(reason || "failed to inspect conflicts")
      if (cb)
        cb(false, error)
    }, token)
  }

  function resolve(endpoint, projectId, workId, resolutions, cb) {
    if (!endpoint || !projectId || !workId) {
      const reason = "missing endpoint, project or work"
      error = reason
      if (cb)
        cb(false, reason)
      return
    }
    let body
    if (resolutions === "abort") {
      body = { abort: true }
    } else if (resolutions && typeof resolutions === "object" && (resolutions.abort === true || resolutions.resolutions !== undefined)) {
      body = {}
      if (resolutions.abort === true) {
        body.abort = true
      } else {
        body.resolutions = resolutions.resolutions
        if (typeof resolutions.message === "string" && resolutions.message !== "")
          body.message = resolutions.message
      }
    } else {
      body = { resolutions: resolutions || {} }
    }
    busy = true
    error = ""
    const path = "/v1/projects/" + encodeURIComponent(projectId) + "/works/" + encodeURIComponent(workId) + "/conflicts/resolve"
    transport.call(endpoint, "POST", path, body, false, payload => {
      busy = false
      error = ""
      if (!payload || !payload.aborted)
        conflictData = null
      resolved(payload)
      if (cb)
        cb(true, payload)
    }, reason => {
      busy = false
      error = String(reason || "failed to resolve conflicts")
      if (cb)
        cb(false, error)
    }, token)
  }

  function mergeBatch(endpoint, projectId, workIds, opts, cb) {
    if (!endpoint || !projectId || !Array.isArray(workIds) || workIds.length === 0) {
      const reason = "missing endpoint, project or work_ids"
      error = reason
      if (cb)
        cb(false, reason)
      return
    }
    const body = { work_ids: workIds }
    if (opts && typeof opts.stop_on_conflict === "boolean")
      body.stop_on_conflict = opts.stop_on_conflict
    if (opts && typeof opts.atomic === "boolean")
      body.atomic = opts.atomic
    busy = true
    error = ""
    const path = "/v1/projects/" + encodeURIComponent(projectId) + "/works/merge-batch"
    transport.call(endpoint, "POST", path, body, false, payload => {
      busy = false
      error = ""
      batchMerged(payload)
      if (cb)
        cb(true, payload)
    }, reason => {
      busy = false
      error = String(reason || "failed to merge works")
      if (cb)
        cb(false, error)
    }, token)
  }

  function startDeviceAuth(endpoint, projectId, provider, cb) {
    if (!endpoint || !projectId || !provider) {
      const reason = "missing endpoint, project or provider"
      error = reason
      if (cb)
        cb(false, reason)
      return
    }
    busy = true
    error = ""
    const path = "/v1/projects/" + encodeURIComponent(projectId) + "/auth/" + encodeURIComponent(provider) + "/device"
    transport.call(endpoint, "POST", path, {}, false, payload => {
      busy = false
      error = ""
      deviceAuthStarted(payload)
      if (cb)
        cb(true, payload)
    }, reason => {
      busy = false
      error = String(reason || "failed to start device authorization")
      if (cb)
        cb(false, error)
    }, token)
  }
}
