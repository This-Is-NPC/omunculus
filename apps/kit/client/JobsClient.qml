import QtQuick

// JobsClient is the project's scheduled jobs on the server: the list, kept
// until the project changes, a job's history, the preview of a schedule, and
// the actions on a job. Each action goes through the API; a refusal is told
// as the sentence the server gave, or handed to `failed` when one is given.
QtObject {
  id: root

  // What the jobs are read through: a Project or a Conversation, anything with
  // `project`, `socket`, `base`, `http` and `call()`.
  property var client: null
  // The registry whose project stream carries job ticks; when set, a job or
  // job fire refreshes this list on its own path.
  property var registry: null
  // The jobs the window may read, each with its totals, and whether they were read.
  property var items: []
  property bool loaded: false
  property bool fetching: false
  property bool pending: false

  readonly property string base: client ? client.base + "/jobs" : ""

  function path(ref) { return base + "/" + encodeURIComponent(ref) }

  // Reads the list again. A burst of job ticks coalesces through the settle
  // timer; an in-flight request keeps one pending reload.
  function load() {
    if (fetching) {
      pending = true
      return
    }
    const on = client.project
    fetching = true
    pending = false
    client.call("GET", base, null, false, data => {
      fetching = false
      if (on !== client.project) {
        if (pending) { pending = false; load() }
        return
      }
      items = data.items
      loaded = true
      if (pending) load()
    }, () => {
      fetching = false
      if (pending) load()
    })
  }

  // A job's newest events, oldest first; `done` gets the list.
  function history(ref, done) {
    const on = client.project
    client.call("GET", path(ref) + "/history?limit=500", null, false, data => {
      if (on === client.project)
        done(data.events)
    })
  }

  // The next fires and the estimated cost of a schedule, `request` as
  // Jobs.previewOf gives it.
  function preview(request, done, failed) {
    const on = client.project
    client.http.previewJob(client.socket, on, request, data => {
      if (on === client.project)
        done(data)
    }, failed)
  }

  // Makes a job; `done` follows once it exists.
  function create(body, done, failed) {
    client.call("POST", base, body, true, () => {
      load()
      done()
    }, failed)
  }

  // Does `action` (edit, duplicate, pause, resume, run or archive) to the job
  // `ref`, `body` its fields; `done` follows once it was done.
  function act(ref, action, body, done, failed) {
    client.call("POST", path(ref) + "/actions/" + action, Object.assign({ channel: "console" }, body), true, () => {
      load()
      if (done)
        done()
    }, failed)
  }

  // A job the window may read, by id or by name.
  function find(ref) { return items.find(job => job.id === ref || job.name === ref) || null }

  readonly property Connections follows: Connections {
    target: root.client
    function onProjectChanged() {
      root.settle.stop()
      root.items = []
      root.loaded = false
      root.fetching = false
      root.pending = false
    }
  }

  readonly property Timer settle: Timer {
    interval: 250
    onTriggered: root.load()
  }

  readonly property Connections stream: Connections {
    target: root.registry
    function onJobsStale(projectId, event) {
      if (root.client && projectId === root.client.project)
        root.settle.restart()
    }
  }
}
