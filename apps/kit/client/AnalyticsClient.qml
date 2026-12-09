import QtQuick
import "Analytics.js" as Analytics

// AnalyticsClient reads cross-project analytics from GET /v1/analytics and
// per-project sandbox process resources from GET /v1/projects/:id/resources,
// over either a local Unix socket or a remote HTTP/HTTPS endpoint.
QtObject {
  id: root

  // Optional shared Http transport; falls back to an internal instance.
  property var http: null
  readonly property Http ownedHttp: Http {}
  readonly property Http transport: http || ownedHttp

  // Latest GET /v1/analytics payload: {totals, top_agents, top_projects, top_models, daily, resources}.
  property var data: null
  // Latest GET /v1/projects/:id/resources payload: {active_processes, rss_bytes, peak_rss_bytes, cpu_ms, runs}.
  property var projectResources: null
  property bool loading: false
  property string error: ""
  property int days: 7
  property string projectFilter: ""
  property string nodeFilter: ""

  signal updated(var data)
  signal resourcesUpdated(string projectId, var resources)

  property int refreshGeneration: 0
  property int resourcesGeneration: 0

  function refresh(endpoint, token) {
    if (!endpoint) {
      error = "missing endpoint"
      return
    }
    const gen = ++refreshGeneration
    const windowDays = Math.max(1, parseInt(days, 10) || 7)
    let path = "/v1/analytics?days=" + windowDays
    if (projectFilter !== "")
      path += "&project_id=" + encodeURIComponent(projectFilter)
    loading = true
    error = ""
    transport.call(endpoint, "GET", path, null, false, payload => {
      if (gen !== refreshGeneration)
        return
      data = payload
      loading = false
      error = ""
      updated(payload)
    }, reason => {
      if (gen !== refreshGeneration)
        return
      loading = false
      error = String(reason || "analytics request failed")
    }, token)
  }

  function refreshMany(targets) {
    const valid = (Array.isArray(targets) ? targets : []).filter(t => {
      const ep = t && t.endpoint ? String(t.endpoint).trim() : ""
      return ep !== "" && !ep.startsWith("/none/")
    })
    if (valid.length === 0) {
      error = "missing endpoint"
      return
    }
    if (valid.length === 1) {
      refresh(valid[0].endpoint, valid[0].token || "")
      return
    }
    const gen = ++refreshGeneration
    const windowDays = Math.max(1, parseInt(days, 10) || 7)
    let path = "/v1/analytics?days=" + windowDays
    if (projectFilter !== "")
      path += "&project_id=" + encodeURIComponent(projectFilter)
    loading = true
    error = ""

    let remaining = valid.length
    const succeeded = []
    const failedNodes = []
    const failedReasons = []

    const finalize = () => {
      if (gen !== refreshGeneration)
        return
      if (succeeded.length > 0) {
        const merged = Analytics.merge(succeeded)
        data = merged
        loading = false
        error = failedNodes.length > 0 ? ("Unreachable node(s): " + failedNodes.join(", ")) : ""
        updated(merged)
      } else {
        loading = false
        error = failedReasons[0] || "analytics request failed"
      }
    }

    for (let i = 0; i < valid.length; i++) {
      const target = valid[i]
      const nodeLabel = String(target.nodeId || target.endpoint || "node")
      transport.call(target.endpoint, "GET", path, null, false, payload => {
        if (gen !== refreshGeneration)
          return
        succeeded.push({ nodeId: String(target.nodeId || ""), report: payload })
        if (--remaining === 0)
          finalize()
      }, reason => {
        if (gen !== refreshGeneration)
          return
        failedNodes.push(nodeLabel)
        failedReasons.push(String(reason || "analytics request failed"))
        if (--remaining === 0)
          finalize()
      }, target.token || "")
    }
  }

  function fetchProjectResources(endpoint, projectId, token) {
    if (!endpoint || !projectId) {
      error = "missing endpoint or project"
      return
    }
    const gen = ++resourcesGeneration
    const path = "/v1/projects/" + encodeURIComponent(projectId) + "/resources"
    transport.call(endpoint, "GET", path, null, false, payload => {
      if (gen !== resourcesGeneration)
        return
      projectResources = payload
      resourcesUpdated(projectId, payload)
    }, reason => {
      if (gen !== resourcesGeneration)
        return
      error = String(reason || "resources request failed")
    }, token)
  }
}
