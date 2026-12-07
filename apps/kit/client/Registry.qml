import QtQuick
import "Projects.js" as Projects

// Registry is the server's list of projects as a window reads it: every
// project the client's socket lists, as {id, socket}, and, while it is
// watched, each one's works, setup, conversations and conversation summaries,
// kept current from the project's stream, and the projects that did not
// answer. `projectRows` and `elsewhere` fold them for the pages that list
// projects with their state.
QtObject {
  id: root

  // The window's own project client: its socket lists the registry, and its
  // project is the one the window is on.
  required property Project client
  readonly property var me: client.identity
  readonly property string project: client.project
  readonly property Http http: client.http

  // The configured peer nodes returned by GET /v1/nodes.
  property var nodes: []
  // Whether to also query configured peer nodes for their projects.
  property bool discoverRemoteProjects: true
  property var localProjects: []
  property var remoteProjectsByNode: ({})

  // The projects listed, in the order of their ids, and by project id its
  // works, its setup as the config route gives it, its conversations, the
  // runs open on its works (run id -> work id), the runs and requests of every
  // readable conversation, and your read marks; and the ids of those whose
  // socket did not answer.
  property var boardProjects: []
  property var boardWorks: ({})
  property var boardSetups: ({})
  property var boardConversations: ({})
  property var boardRuns: ({})
  property var boardProjectRuns: ({})
  property var boardProjectRequests: ({})
  property var boardReadMarks: ({})
  property var unreachable: ({})
  // Conversation id -> its summary, as Projects.summary reads it from its snapshot.
  property var summaries: ({})
  // Whether the registry is watched, and whether its projects' streams are
  // read, once the projects are known.
  property bool registryWanted: false
  property bool watching: false
  // Each project as a row of the projects page, in its order, and how many
  // conversations need you in the projects the window is not on.
  readonly property var projectRows: Projects.sort(Projects.rows({
    projects: boardProjects, conversations: boardConversations, works: boardWorks, summaries: summaries,
    unreachable: new Set(Object.keys(unreachable)), current: project
  }))
  readonly property int elsewhere: Projects.elsewhere(projectRows)
  readonly property var board: [].concat(...boardProjects.map(place => boardWorks[place.id] || []))
  // The works an agent runs on now, each as "project/work id".
  readonly property var boardBusy: [].concat(...Object.keys(boardRuns).map(id => Object.values(boardRuns[id]).map(work => id + "/" + work)))

  // The conversations of the window's own project changed.
  signal conversationsStale()
  // A job or job fire changed on a project's stream; the job list reads again.
  signal jobsStale(string projectId, var event)

  // Reads each conversation's snapshot in turn, on its project's socket, for
  // its line in the history and its name on the board.
  function summarize(place, ids) {
    if (ids.length === 0)
      return
    const rest = () => summarize(place, ids.slice(1))
    const base = "/v1/projects/" + place.id + "/conversations/" + ids[0]
    const keepSummary = (data, ended) => {
      const next = Object.assign({}, summaries)
      next[ids[0]] = Projects.summary(data, ended, me)
      summaries = next
      rest()
    }
    http.call(place.socket, "GET", base + "/snapshot", null, false, data => {
      if (Projects.unsettled(Projects.summary(data, "", me)))
        lastEnd(place, base, "", "", ended => keepSummary(data, ended))
      else
        keepSummary(data, "")
    }, rest)
  }

  // Reads the events of a conversation after `cursor`, a page at a time, and
  // gives `done` why its last run to end failed, "" when it did not.
  function lastEnd(place, base, cursor, ended, done) {
    http.call(place.socket, "GET", base + "/events" + (cursor !== "" ? "?after=" + cursor : ""), null, false, data => {
      const events = data.events
      const error = events.some(event => event.type === "end-run") ? Projects.ended(events) : ended
      if (events.length < 500)
        done(error)
      else
        lastEnd(place, base, events[events.length - 1].cursor, error, done)
    }, () => done(ended))
  }

  // Merges local and discovered remote-node projects into `boardProjects`,
  // keeping local entries authoritative on id collision, and starts reading
  // newly discovered projects while watched.
  function mergeProjects() {
    const byId = {}
    for (const item of localProjects)
      byId[item.id] = item
    const activeNodeIds = new Set(nodes.map(node => node.id))
    for (const [nodeId, list] of Object.entries(remoteProjectsByNode)) {
      if (!activeNodeIds.has(nodeId))
        continue
      for (const item of list || []) {
        if (!byId[item.id])
          byId[item.id] = item
      }
    }
    const listed = Object.values(byId).sort((a, b) => a.id.localeCompare(b.id))
    const read = new Set(watching ? boardProjects.map(place => place.id) : [])
    if (JSON.stringify(listed) !== JSON.stringify(boardProjects))
      boardProjects = listed
    if (!registryWanted)
      return
    listed.filter(place => !read.has(place.id)).forEach(readProject)
    watching = true
  }

  // Fetches peer nodes from GET /v1/nodes and optionally discovers projects
  // hosted on each configured remote node, tagging them with `nodeId`.
  function loadNodes() {
    client.call("GET", "/v1/nodes", null, false, data => {
      const listed = (data.items || []).slice().sort((a, b) => String(a.id || "").localeCompare(String(b.id || "")))
      nodes = listed
      const activeIds = new Set(listed.map(node => node.id))
      const nextRemote = {}
      for (const [nodeId, list] of Object.entries(remoteProjectsByNode)) {
        if (activeIds.has(nodeId))
          nextRemote[nodeId] = list
      }
      remoteProjectsByNode = nextRemote
      mergeProjects()
      if (!discoverRemoteProjects)
        return
      for (const node of listed) {
        const endpoint = node.kind === "http" ? String(node.url || "") : String(node.socket || "")
        if (endpoint === "" || endpoint === client.socket)
          continue
        http.call(endpoint, "GET", "/v1/projects", null, false, remoteData => {
          const items = (remoteData.items || []).map(item => Object.assign({}, item, {
            socket: item.socket || endpoint,
            nodeId: node.id,
            nodeKind: node.kind
          }))
          keep("remoteProjectsByNode", node.id, items)
          mergeProjects()
        }, () => {})
      }
    }, () => {})
  }

  // Reads the projects of the registry, in the order of their ids; while
  // the registry is watched, each one not read yet is read in full.
  function loadProjects() {
    client.call("GET", "/v1/projects", null, false, data => {
      localProjects = (data.items || []).map(item => Object.assign({}, item, { nodeId: item.nodeId || "" }))
      mergeProjects()
    })
    loadNodes()
  }

  // Follows every project while the window is entered, from what each
  // project's stream sends from its start.
  function watchRegistry(on) {
    registryWanted = on
    watching = false
    if (!on)
      return
    boardRuns = {}
    loadProjects()
  }

  function readProject(place) {
    loadWorks(place)
    loadBoardConversations(place, true)
    loadProjectRuns(place)
    loadProjectRequests(place)
    loadReadMarks(place)
    http.setup(place.socket, place.id, read => keep("boardSetups", place.id, read))
  }

  function loadWorks(place) {
    http.call(place.socket, "GET", "/v1/projects/" + place.id + "/works", null, false, data => {
      const works = data.items.map(work => Object.assign({ project: place.id }, work))
      keep("boardWorks", place.id, works)
    }, () => {})
  }

  // Reads a project's conversations, and, with `all`, each one's summary;
  // a socket that does not answer marks its project not reachable.
  function loadBoardConversations(place, all) {
    http.call(place.socket, "GET", "/v1/projects/" + place.id + "/conversations", null, false, data => {
      keep("boardConversations", place.id, data.items)
      if (unreachable[place.id]) {
        const rest = Object.assign({}, unreachable)
        delete rest[place.id]
        unreachable = rest
      }
      if (all)
        summarize(place, data.items.map(item => item.id))
    }, () => keep("unreachable", place.id, true))
  }

  function loadProjectRuns(place) {
    http.call(place.socket, "GET", "/v1/projects/" + place.id + "/runs", null, false, data => {
      keep("boardProjectRuns", place.id, data.items)
    }, () => {})
  }

  function loadProjectRequests(place) {
    http.call(place.socket, "GET", "/v1/projects/" + place.id + "/requests", null, false, data => {
      keep("boardProjectRequests", place.id, data.items)
    }, () => {})
  }

  // Reads the server-side per-principal read marks. A read mark is plain SQL
  // on the server, so loading or writing one never marks anything stale.
  // Keeps any newer local mark in place so an in-flight load cannot regress an
  // optimistic write.
  function loadReadMarks(place) {
    http.call(place.socket, "GET", "/v1/projects/" + place.id + "/read-marks", null, false, data => {
      const marks = Object.assign({}, boardReadMarks[place.id] || {})
      for (const mark of data.items) {
        const current = marks[mark.conversation_id]
        marks[mark.conversation_id] = current && (Number(current.read_sequence) || 0) > (Number(mark.read_sequence) || 0) ? current : mark
      }
      keep("boardReadMarks", place.id, marks)
    }, () => {})
  }

  // Writes a server-side read mark and keeps it locally, before the request
  // settles so the sidebar reads it at once. The write does not publish
  // :events, so it must not cause a refresh storm; a failed write stays
  // optimistic until a later load of the marks reconciles it.
  function markRead(place, conversationId, readSequence, readEventId) {
    const optimistic = { conversation_id: conversationId, read_sequence: readSequence }
    if (readEventId)
      optimistic.read_event_id = readEventId
    const marks = Object.assign({}, boardReadMarks[place.id] || {})
    marks[conversationId] = optimistic
    keep("boardReadMarks", place.id, marks)
    const body = { read_sequence: readSequence }
    if (readEventId)
      body.read_event_id = readEventId
    http.call(place.socket, "PUT", "/v1/projects/" + place.id + "/conversations/" + conversationId + "/read-mark", body, false, data => {
      const answer = data || optimistic
      const next = Object.assign({}, boardReadMarks[place.id] || {})
      const current = next[conversationId]
      next[conversationId] = current && (Number(current.read_sequence) || 0) > (Number(answer.read_sequence) || 0) ? current : answer
      keep("boardReadMarks", place.id, next)
    }, () => {})
  }

  // What an event of a project's stream changes: the runs open, the
  // project's works, the summary of the conversation it is of, and, for a
  // new conversation, the project's conversations. Job ticks take their own
  // path so they never mark works or summaries stale.
  function boardEvent(place, event) {
    const mark = Projects.stale(event)
    if (mark.jobs) {
      jobsStale(place.id, event)
      return
    }
    if (!mark.works && !mark.runs && !mark.requests && !mark.conversations && !mark.summaries)
      return
    if (event.type === "start-run" || event.type === "end-run") {
      const runs = Object.assign({}, boardRuns[place.id] || {})
      if (event.type === "start-run")
        runs[event.run_id] = event.work_id || ""
      else
        delete runs[event.run_id]
      keep("boardRuns", place.id, runs)
    }
    if (mark.runs) staleProjectRuns[place.id] = place
    if (mark.requests) staleProjectRequests[place.id] = place
    if (mark.conversations) staleConversations[place.id] = place
    if (mark.summaries) staleSummaries[event.conversation_id] = place
    if (mark.works) staleWorks[place.id] = place
    settle.restart()
  }

  // The projects whose works, runs, requests or conversations are read again,
  // and the conversations summarized again (id -> its project), once events pause.
  property var staleWorks: ({})
  property var staleProjectRuns: ({})
  property var staleProjectRequests: ({})
  property var staleConversations: ({})
  property var staleSummaries: ({})
  function refreshStale() {
    Object.values(staleWorks).forEach(place => loadWorks(place))
    Object.values(staleProjectRuns).forEach(place => loadProjectRuns(place))
    Object.values(staleProjectRequests).forEach(place => loadProjectRequests(place))
    Object.values(staleConversations).forEach(place => {
      loadBoardConversations(place, false)
      if (place.id === project)
        conversationsStale()
    })
    const ids = {}
    for (const [id, place] of Object.entries(staleSummaries))
      (ids[place.id] = ids[place.id] || { place: place, list: [] }).list.push(id)
    Object.values(ids).forEach(each => summarize(each.place, each.list))
    staleWorks = {}
    staleProjectRuns = {}
    staleProjectRequests = {}
    staleConversations = {}
    staleSummaries = {}
  }

  function keep(map, key, value) {
    const next = Object.assign({}, root[map])
    next[key] = value
    root[map] = next
  }

  readonly property Timer settle: Timer {
    interval: 250
    onTriggered: root.refreshStale()
  }
  readonly property Instantiator streams: Instantiator {
    model: root.watching ? root.boardProjects : []
    delegate: EventStream {
      required property var modelData
      // The cursor it resumes after.
      property string cursor: ""
      socket: modelData.socket
      token: modelData.token || ""
      path: "/v1/projects/" + modelData.id + "/stream" + (cursor !== "" ? "?after=" + cursor : "")
      onReceived: event => {
        if (event.cursor)
          cursor = event.cursor
        root.boardEvent(modelData, event)
      }
      Component.onCompleted: start()
    }
  }
}
