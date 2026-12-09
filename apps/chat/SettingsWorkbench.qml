pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/client"
import "kit/ui"

// SettingsWorkbench is the unified 9-section Settings workbench grouped into
// Workspace, Capabilities, and Access & Runtime across a 4-column Obsidian
// layout (Sections | Master List | Detail Editor | Inspector) that collapses
// cleanly on medium and phone viewports. Takes zero required properties and
// reads the Omunculus singleton directly.
Rectangle {
  id: root
  objectName: "settingsWorkbench"

  property bool phone: Omunculus.phone
  property string section: "projects"
  property string selectedKey: ""
  property string listQuery: ""
  property string toolCategory: "all"
  property bool inspectorOpen: false
  property bool mobileDetail: false

  // Live config document & auxiliary catalogs loaded from the active project.
  property var fullSetup: Omunculus.setup
  property var catalog: null
  property var omapass: null
  property var providerCatalog: []
  property var discoveredModelsByProvider: ({})
  property string modelDiscoveryFilter: ""
  property bool loadingSetup: false
  property bool loadingCatalog: false
  property bool loadingProviders: false
  property bool saving: false
  property string statusNotice: ""
  property string statusError: ""
  // Matches unified Theme.size.formControl height across inputs, dropdowns, and dense buttons.
  readonly property int fieldControlHeight: Theme.size.formControl

  // Draft state for editable items.
  property string draftName: ""
  property string originalName: ""
  property bool creatingNew: false
  property var draft: ({})

  // Model probe state.
  property bool probingModel: false
  property string probeOutput: ""
  property bool probeFailed: false

  // OAuth Device Authorization live session state.
  property bool deviceAuthBusy: false
  property string deviceAuthStatus: "idle"
  property string deviceAuthError: ""
  property var deviceAuthSession: null

  // Node connection test results keyed by node id.
  property var nodeTests: ({})

  // Policy draft fields ([policy], [policy.budget]) plus read-only [worktree] and [store] mirrors.
  property var policyDraft: ({})
  property var worktreeDraft: ({})
  property var storeDraft: ({})

  readonly property bool narrow: phone || width < 860
  readonly property bool showInspector: !narrow && inspectorOpen && width >= 1180
  readonly property var doc: fullSetup && fullSetup.document ? fullSetup.document : ({})
  readonly property string revision: fullSetup && fullSetup.revision ? String(fullSetup.revision) : ""
  readonly property var literalKeys: fullSetup && Array.isArray(fullSetup.literal_keys) ? fullSetup.literal_keys : []
  readonly property var conflictsApi: Omunculus.conflictsClient || fallbackConflicts

  readonly property var sectionGroups: [
    {
      title: "WORKSPACE",
      items: [
        { key: "projects", label: "Projects", shortLabel: "PROJECTS", icon: "folder" },
        { key: "agents", label: "Agents", shortLabel: "AGENTS", icon: "users" },
        { key: "workflows", label: "Workflows", shortLabel: "WORKFLOWS", icon: "workflow" }
      ]
    },
    {
      title: "CAPABILITIES",
      items: [
        { key: "models", label: "Models", shortLabel: "MODELS", icon: "cpu" },
        { key: "tools", label: "Tools, MCP & Skills", shortLabel: "TOOLS & MCP", icon: "tools" }
      ]
    },
    {
      title: "ACCESS & RUNTIME",
      items: [
        { key: "providers", label: "Providers & Auth", shortLabel: "PROVIDERS", icon: "key" },
        { key: "secrets", label: "Secrets", shortLabel: "SECRETS", icon: "lock" },
        { key: "nodes", label: "Nodes", shortLabel: "NODES", icon: "server" },
        { key: "policy", label: "Policy", shortLabel: "POLICY", icon: "shield" }
      ]
    }
  ]

  readonly property var sections: sectionGroups.reduce((acc, group) => acc.concat(group.items), [])

  readonly property var policySubsections: [
    { key: "core", title: "Execution & Retries", subtitle: "max_retries · max_reopens · defaults", editable: true },
    { key: "budget", title: "Budget Guardrails", subtitle: "limit_usd · warn_pct · on_exceed", editable: true },
    { key: "worktree", title: "Worktree Isolation", subtitle: "prefix · setup_hook · ports (toml)", editable: false },
    { key: "store", title: "Artifact Store", subtitle: "temp_ttl_days retention TTL (toml)", editable: false }
  ]

  // Normalized list of secret references for SecretPicker.
  readonly property var secretEntries: {
    const entries = []
    const seen = {}
    const pushEntry = (uri, label, source, bound) => {
      if (!uri || seen[uri])
        return
      seen[uri] = true
      entries.push({ uri: uri, label: label || "", source: source || "", bound: bound })
    }
    if (omapass && omapass.installed && Array.isArray(omapass.accounts)) {
      for (const acc of omapass.accounts) {
        const account = String(acc.account || "").trim()
        if (account !== "")
          pushEntry("omapass://" + account, acc.folder ? (acc.folder + " / " + account) : account, "OMAPASS", true)
      }
    }
    const authMap = doc.auth || {}
    for (const key of Object.keys(authMap)) {
      const val = authMap[key]
      if (val && typeof val.key === "string" && val.key !== "") {
        const k = val.key
        if (k.startsWith("$") || k.startsWith("omapass://"))
          pushEntry(k, "provider: " + key, k.startsWith("$") ? "ENV" : "OMAPASS", true)
      }
    }
    const secMap = doc.secrets || {}
    for (const key of Object.keys(secMap)) {
      const val = secMap[key]
      const ref = typeof val === "string" ? val : (val && (val.uri || val.key || val.value) ? String(val.uri || val.key || val.value) : "")
      if (ref !== "")
        pushEntry(ref, "secret: " + key, ref.startsWith("$") ? "ENV" : (ref.startsWith("omapass://") ? "OMAPASS" : "REF"), true)
    }
    for (const tpl of (Array.isArray(providerCatalog) ? providerCatalog : [])) {
      const hint = tpl && typeof tpl.key_hint === "string" ? tpl.key_hint.trim() : ""
      if (hint !== "")
        pushEntry(hint, (tpl.label || tpl.id || "provider") + " env var", "ENV", undefined)
    }
    return entries
  }

  readonly property var allAgentNames: {
    const names = new Set()
    for (const a of (fullSetup && Array.isArray(fullSetup.agents) ? fullSetup.agents : []))
      if (a && a.name) names.add(a.name)
    for (const k of Object.keys(doc.agents || {}))
      names.add(k)
    return Array.from(names).sort()
  }

  readonly property var allModelNames: {
    const names = new Set()
    for (const m of (fullSetup && Array.isArray(fullSetup.models) ? fullSetup.models : []))
      if (m && m.name) names.add(m.name)
    for (const k of Object.keys(doc.models || {}))
      names.add(k)
    return Array.from(names).sort()
  }

  readonly property var allProviderNames: Object.keys(doc.auth || {}).filter(k => k !== "store").sort()

  readonly property var allWorkspaceNames: {
    const names = new Set()
    for (const w of (fullSetup && Array.isArray(fullSetup.workspaces) ? fullSetup.workspaces : []))
      if (w && w.name) names.add(w.name)
    for (const k of Object.keys(doc.workspaces || {}))
      names.add(k)
    return Array.from(names).sort()
  }

  readonly property var allWorkflowNames: {
    const names = new Set()
    for (const wf of (fullSetup && Array.isArray(fullSetup.workflows) ? fullSetup.workflows : []))
      if (wf && wf.name) names.add(wf.name)
    for (const k of Object.keys(doc.workflows || {}))
      names.add(k)
    return Array.from(names).sort()
  }

  // Computed master list items for the active section.
  readonly property var masterItems: {
    const q = listQuery.trim().toLowerCase()
    const match = (a, b) => q === "" || String(a || "").toLowerCase().indexOf(q) >= 0 || String(b || "").toLowerCase().indexOf(q) >= 0
    const list = []

    if (section === "workflows") {
      for (const name of allWorkflowNames) {
        const stored = (doc.workflows || {})[name]
        const setupWf = (fullSetup && Array.isArray(fullSetup.workflows) ? fullSetup.workflows : []).find(w => w.name === name)
        const steps = stored && Array.isArray(stored.steps) ? stored.steps : (setupWf && Array.isArray(setupWf.steps) ? setupWf.steps : [])
        const sub = steps.length + (steps.length === 1 ? " stage" : " stages") + (stored ? "" : " · pack")
        if (match(name, sub))
          list.push({ key: name, title: name, subtitle: sub, badge: stored ? "OWN" : "PACK", tone: stored ? Theme.primary : Theme.dim })
      }
    } else if (section === "tools") {
      const tools = catalog && Array.isArray(catalog.tools) ? catalog.tools : []
      for (const t of tools) {
        const isSkill = t.kind === "skill"
        if (toolCategory === "tools" && isSkill) continue
        if (toolCategory === "skills" && !isSkill) continue
        if (toolCategory === "mcp") continue
        const key = (isSkill ? "skill:" : "tool:") + t.name
        const sub = t.description || (isSkill ? "skill" : "tool")
        if (match(t.name, sub))
          list.push({ key: key, title: isSkill ? t.name.replace(/^skill\./, "") : t.name, subtitle: sub, badge: isSkill ? "SKILL" : "TOOL", tone: isSkill ? Theme.magenta : Theme.secondary, payload: t, entryKind: isSkill ? "skill" : "tool" })
      }
      if (toolCategory === "all" || toolCategory === "mcp") {
        const mcps = catalog && Array.isArray(catalog.mcp) ? catalog.mcp : []
        for (const m of mcps) {
          const name = m.name || m.id || "mcp"
          const sub = Array.isArray(m.command) ? m.command.join(" ") : String(m.command || "MCP server")
          if (match(name, sub))
            list.push({ key: "mcp:" + name, title: name, subtitle: sub, badge: "MCP", tone: Theme.primary, payload: m, entryKind: "mcp" })
        }
      }
    } else if (section === "secrets") {
      const secMap = doc.secrets || {}
      for (const name of Object.keys(secMap).sort()) {
        const raw = secMap[name]
        const ref = typeof raw === "string" ? raw : (raw && (raw.uri || raw.key || raw.value) ? String(raw.uri || raw.key || raw.value) : "")
        if (match(name, ref))
          list.push({ key: name, title: name, subtitle: ref || "unbound secret", badge: ref !== "" ? "BOUND" : "MISSING", tone: ref !== "" ? Theme.success : Theme.warning, payload: raw, secretName: name })
      }
    } else if (section === "providers") {
      for (const name of allProviderNames) {
        const table = (doc.auth || {})[name] || {}
        const kind = String(table.kind || "api_key")
        const isLit = literalKeys.includes(name)
        const hasKey = isLit || (typeof table.key === "string" && table.key !== "")
        const baseUrl = typeof table.url === "string" ? table.url.trim() : ""
        const authPart = kind === "api_key" ? (hasKey ? "bound" : "login") : (kind === "none" ? "no auth" : kind)
        const sub = [baseUrl !== "" ? baseUrl : kind, baseUrl !== "" ? authPart : (kind === "api_key" ? authPart : "")].filter(Boolean).join(" · ")
        if (match(name, sub))
          list.push({ key: name, title: name, subtitle: sub, badge: kind.toUpperCase(), tone: kind === "oauth-device" ? Theme.primary : Theme.secondary })
      }
    } else if (section === "nodes") {
      for (const n of allNodes) {
        if (n.isCurrent) {
          const target = n.kind === "http" ? (n.url || "") : (n.socket || "")
          const title = n.displayName || "local (this node)"
          const sub = target || (n.connected ? "connected" : "disconnected")
          if (match(title, sub) || match("current local", target))
            list.push({ key: n.id, title: title, subtitle: sub, badge: "CURRENT", tone: n.connected ? Theme.success : Theme.warning, payload: n })
        } else {
          const target = n.kind === "http" ? (n.url || "") : (n.socket || "")
          const labelBadge = n.sameHost ? "SAME HOST" : "REMOTE"
          const badgeTone = n.sameHost ? Theme.secondary : (n.auth_configured ? Theme.success : Theme.dim)
          if (match(n.id, target))
            list.push({ key: n.id, title: n.id, subtitle: target || "no target", badge: labelBadge, tone: badgeTone, payload: n })
        }
      }
    } else if (section === "projects") {
      const projs = Omunculus.registry && Array.isArray(Omunculus.registry.boardProjects) ? Omunculus.registry.boardProjects : []
      for (const p of projs) {
        const active = p.id === Omunculus.project
        const sub = (p.nodeId ? ("node: " + p.nodeId + " · ") : "local · ") + String(p.socket || "")
        if (match(p.id, sub))
          list.push({ key: p.id, title: p.id, subtitle: sub, badge: active ? "ACTIVE" : (p.nodeId ? "REMOTE" : "LOCAL"), tone: active ? Theme.primary : Theme.dim, payload: p })
      }
    } else if (section === "models") {
      for (const name of allModelNames) {
        const table = (doc.models || {})[name]
        const setupM = (fullSetup && Array.isArray(fullSetup.models) ? fullSetup.models : []).find(m => m.name === name)
        const api = table && table.api ? table.api : (setupM && setupM.api ? setupM.api : "")
        const prov = table && table.provider ? table.provider : (setupM && setupM.provider ? setupM.provider : "")
        const sub = [prov, api].filter(Boolean).join(" · ") || "model"
        if (match(name, sub))
          list.push({ key: name, title: name, subtitle: sub, badge: table && Array.isArray(table.fallback) && table.fallback.length > 0 ? ("+" + table.fallback.length + " FB") : "MODEL", tone: Theme.secondary })
      }
    } else if (section === "agents") {
      for (const name of allAgentNames) {
        const stored = (doc.agents || {})[name]
        const setupA = (fullSetup && Array.isArray(fullSetup.agents) ? fullSetup.agents : []).find(a => a.name === name)
        const depth = stored && stored.depth !== undefined ? stored.depth : (setupA && setupA.depth !== undefined ? setupA.depth : 0)
        const model = stored && stored.model ? stored.model : (setupA && setupA.model ? setupA.model : "")
        const sub = "L" + depth + (model ? (" · " + model) : "") + (stored ? "" : " · pack")
        if (match(name, sub))
          list.push({ key: name, title: name, subtitle: sub, badge: "L" + depth, tone: Omunculus.talk.toneOf(name), agentName: name })
      }
    } else if (section === "policy") {
      for (const ps of policySubsections) {
        if (match(ps.title, ps.subtitle))
          list.push({ key: ps.key, title: ps.title, subtitle: ps.subtitle, badge: ps.editable ? "POLICY" : "TOML", tone: ps.editable ? Theme.primary : Theme.dim })
      }
    }
    return list
  }

  readonly property var allNodes: {
    const list = []
    const curSock = String(Omunculus.socket || (Omunculus.client ? Omunculus.client.socket : "") || "").trim()
    if (curSock !== "" || Omunculus.connected) {
      const curHttp = /^https?:\/\//i.test(curSock)
      list.push({
        id: "__current__",
        displayName: "local (this node)",
        isCurrent: true,
        sameHost: true,
        kind: curHttp ? "http" : "socket",
        url: curHttp ? curSock : "",
        socket: curHttp ? "" : curSock,
        connected: Omunculus.connected,
        auth_configured: true
      })
    }
    const peers = Omunculus.registry && Array.isArray(Omunculus.registry.nodes) ? Omunculus.registry.nodes : []
    for (const n of peers) {
      const enriched = Object.assign({}, n, { isCurrent: false })
      enriched.sameHost = isSameHostNode(enriched)
      list.push(enriched)
    }
    return list
  }

  readonly property bool sectionSupportsAdd:
    section === "projects" || section === "agents" || section === "workflows" || section === "models" || section === "providers" || section === "secrets" || section === "nodes"

  readonly property string addButtonLabel:
    section === "projects" ? "NEW PROJECT"
    : section === "agents" ? "NEW AGENT"
    : section === "workflows" ? "NEW WORKFLOW"
    : section === "models" ? "NEW MODEL"
    : section === "providers" ? "NEW PROVIDER"
    : section === "secrets" ? "NEW SECRET"
    : section === "nodes" ? "NEW NODE"
    : ""

  function isLoopbackUrl(url) {
    const raw = String(url || "").trim()
    if (!/^https?:\/\//i.test(raw))
      return false
    const withoutProto = raw.replace(/^https?:\/\//i, "")
    const hostPort = (withoutProto.split("/")[0] || "").toLowerCase()
    const host = hostPort.startsWith("[")
      ? (hostPort.slice(1, hostPort.indexOf("]")) || "")
      : hostPort.split(":")[0]
    return host === "localhost" || host === "127.0.0.1" || host === "::1" || host === "0.0.0.0"
  }

  function isSameHostNode(node) {
    if (!node)
      return false
    if (node.isCurrent)
      return true
    const kind = String(node.kind || (node.url ? "http" : "socket")).toLowerCase()
    if (kind !== "http")
      return true
    return isLoopbackUrl(node.url)
  }

  function clone(obj) {
    try { return JSON.parse(JSON.stringify(obj || {})) } catch (e) { return ({}) }
  }

  function reloadProviderCatalog(socketOverride) {
    const targetSocket = socketOverride || Omunculus.socket
    if (!targetSocket)
      return
    loadingProviders = true
    Omunculus.client.http.command(targetSocket, "providers", {}, output => {
      loadingProviders = false
      try {
        const parsed = JSON.parse(output)
        const list = parsed && Array.isArray(parsed.providers) ? parsed.providers : []
        providerCatalog = list
        const nextCache = Object.assign({}, discoveredModelsByProvider)
        for (const entry of list) {
          if (entry && entry.id && entry.detected && Array.isArray(entry.models) && entry.models.length > 0) {
            const key = "p:" + entry.id
            if (!nextCache[key] || !nextCache[key].items || nextCache[key].items.length === 0)
              nextCache[key] = { loading: false, error: "", items: entry.models }
          }
        }
        discoveredModelsByProvider = nextCache
      } catch (e) {}
    }, () => {
      loadingProviders = false
    })
  }

  function reloadAll() {
    if (Omunculus.registry)
      Omunculus.registry.loadNodes()
    if (!Omunculus.project || !Omunculus.socket) {
      fullSetup = Omunculus.setup
      syncPolicyDrafts()
      applyPendingTarget()
      return
    }
    const targetProject = Omunculus.project
    const targetSocket = Omunculus.socket
    loadingSetup = true
    Omunculus.client.http.setup(targetSocket, targetProject, data => {
      loadingSetup = false
      if (targetProject !== Omunculus.project)
        return
      fullSetup = data
      if (Omunculus.registry && Omunculus.registry.keep)
        Omunculus.registry.keep("boardSetups", targetProject, data)
      syncPolicyDrafts()
      ensureSelection()
      applyPendingTarget()
    }, () => {
      loadingSetup = false
      fullSetup = Omunculus.setup
      syncPolicyDrafts()
      ensureSelection()
      applyPendingTarget()
    })
    loadingCatalog = true
    Omunculus.client.http.command(targetSocket, "tools", {}, output => {
      loadingCatalog = false
      try { catalog = JSON.parse(output) } catch (e) {}
      applyPendingTarget()
    }, () => {
      loadingCatalog = false
      applyPendingTarget()
    })
    Omunculus.client.http.command(targetSocket, "omapass", {}, output => {
      try { omapass = JSON.parse(output) } catch (e) {}
    }, () => {})
    reloadProviderCatalog(targetSocket)
  }

  function applyPendingTarget() {
    const target = Omunculus.pendingSettingsTarget
    if (!target)
      return
    const legacySecrets = target.section === "tools" && target.subFilter === "secrets"
    const effectiveSection = legacySecrets ? "secrets" : target.section
    const effectiveSubFilter = legacySecrets ? "" : target.subFilter

    const validSection = effectiveSection && root.sections.some(s => s.key === effectiveSection)
    if (validSection) {
      if (root.section !== effectiveSection)
        root.selectSection(effectiveSection)
      else
        root.listQuery = ""
    }
    const validToolFilters = ["all", "tools", "mcp", "skills"]
    if (effectiveSection === "tools" && effectiveSubFilter && validToolFilters.indexOf(effectiveSubFilter) >= 0)
      root.toolCategory = effectiveSubFilter

    if (target.action === "new") {
      if (root.sectionSupportsAdd)
        root.startNewItem()
      Omunculus.pendingSettingsTarget = null
      return
    }

    const itemNeedle = String(target.item || "").trim()
    if (itemNeedle !== "") {
      const needsSetup = root.section !== "nodes" && root.section !== "projects"
      const needsCatalog = root.section === "tools"
      if ((needsSetup && (!root.fullSetup || root.loadingSetup)) || (needsCatalog && root.loadingCatalog))
        return
      const lower = itemNeedle.toLowerCase()
      const hit = root.masterItems.find(entry => {
        const key = String(entry.key || "").toLowerCase()
        const title = String(entry.title || "").toLowerCase()
        const rawName = entry.payload && entry.payload.name ? String(entry.payload.name).toLowerCase() : ""
        const secretName = entry.secretName ? String(entry.secretName).toLowerCase() : ""
        return key === lower || title === lower || rawName === lower || secretName === lower
      })
      if (hit)
        root.pickItem(hit.key)
      Omunculus.pendingSettingsTarget = null
      return
    }

    Omunculus.pendingSettingsTarget = null
  }

  function syncPolicyDrafts() {
    const pol = clone(doc.policy || {})
    if (!pol.budget || typeof pol.budget !== "object")
      pol.budget = {}
    policyDraft = pol
    worktreeDraft = clone(doc.worktree || (fullSetup && fullSetup.worktree) || {})
    storeDraft = clone(doc.store || (fullSetup && fullSetup.store) || {})
  }

  function selectSection(nextSection) {
    section = nextSection
    listQuery = ""
    creatingNew = false
    statusNotice = ""
    statusError = ""
    probeOutput = ""
    mobileDetail = false
    selectedKey = ""
    ensureSelection()
  }

  function ensureSelection() {
    if (creatingNew)
      return
    const items = masterItems
    if (items.length === 0) {
      selectedKey = ""
      draft = ({})
      draftName = ""
      originalName = ""
      return
    }
    const found = items.find(i => i.key === selectedKey)
    if (found)
      loadItemIntoDraft(found.key)
    else
      loadItemIntoDraft(items[0].key)
  }

  function pickItem(key) {
    creatingNew = false
    statusNotice = ""
    statusError = ""
    probeOutput = ""
    loadItemIntoDraft(key)
    if (narrow)
      mobileDetail = true
  }

  function loadItemIntoDraft(key) {
    selectedKey = key
    if (section === "workflows") {
      const stored = (doc.workflows || {})[key]
      const setupWf = (fullSetup && Array.isArray(fullSetup.workflows) ? fullSetup.workflows : []).find(w => w.name === key)
      draftName = key
      originalName = key
      draft = stored ? clone(stored) : { steps: clone(setupWf && setupWf.steps ? setupWf.steps : []) }
    } else if (section === "tools") {
      draftName = key
      originalName = key
      const entry = masterItems.find(i => i.key === key)
      draft = entry && entry.payload ? clone(entry.payload) : ({})
    } else if (section === "secrets") {
      draftName = key
      originalName = key
      const raw = (doc.secrets || {})[key]
      const uri = typeof raw === "string" ? raw : (raw && (raw.uri || raw.key || raw.value) ? String(raw.uri || raw.key || raw.value) : "")
      draft = { uri: uri }
    } else if (section === "nodes") {
      const entry = allNodes.find(n => n.id === key)
      if (entry) {
        draftName = entry.isCurrent ? "local" : String(entry.id || "")
        originalName = entry.isCurrent ? "" : String(entry.id || "")
        draft = {
          kind: String(entry.kind || "socket"),
          socket: String(entry.socket || ""),
          url: String(entry.url || ""),
          token_env: "",
          token: ""
        }
      }
    } else if (section === "providers") {
      draftName = key
      originalName = key
      const stored = (doc.auth || {})[key]
      draft = stored ? clone(stored) : { kind: "api_key", key: "" }
    } else if (section === "models") {
      draftName = key
      originalName = key
      modelDiscoveryFilter = ""
      const stored = (doc.models || {})[key]
      const setupM = (fullSetup && Array.isArray(fullSetup.models) ? fullSetup.models : []).find(m => m.name === key)
      draft = stored ? clone(stored) : { api: (setupM && setupM.api) || "openai-completions", provider: (setupM && setupM.provider) || "", model: (setupM && setupM.model) || "" }
      if (draft.provider || draft.url)
        fetchProviderModels(draft.provider || "", false)
    } else if (section === "agents") {
      draftName = key
      originalName = key
      const stored = (doc.agents || {})[key]
      const setupA = (fullSetup && Array.isArray(fullSetup.agents) ? fullSetup.agents : []).find(a => a.name === key)
      draft = stored ? clone(stored) : clone(setupA || { depth: 1, model: allModelNames[0] || "", text: "" })
      if (agentPromptArea)
        agentPromptArea.text = String(draft.text || "")
    } else if (section === "policy") {
      syncPolicyDrafts()
    }
  }

  function startNewItem() {
    if (section === "projects") {
      newProjectDialog.open()
      return
    }
    creatingNew = true
    statusNotice = ""
    statusError = ""
    probeOutput = ""
    originalName = ""
    if (section === "workflows") {
      draftName = "new-workflow"
      selectedKey = "__new__"
      draft = { steps: [{ name: "plan", agent: allAgentNames[0] || "" }] }
    } else if (section === "secrets") {
      draftName = "api_token"
      selectedKey = "__new__"
      draft = { uri: "" }
    } else if (section === "providers") {
      draftName = ""
      selectedKey = "__new__"
      draft = { kind: "api_key", key: "" }
    } else if (section === "models") {
      draftName = "new-model"
      selectedKey = "__new__"
      modelDiscoveryFilter = ""
      const firstProvider = allProviderNames[0] || ""
      const tpl = catalogForProvider(firstProvider, (doc.auth || {})[firstProvider])
      const api = tpl && tpl.default_api ? tpl.default_api : "openai-completions"
      const initialDraft = { api: api, provider: firstProvider, model: "", url: "", timeout_ms: 120000 }
      if (api === "anthropic-messages") {
        const body = tpl && tpl.default_body ? clone(tpl.default_body) : {}
        if (!body.max_tokens) body.max_tokens = 16384
        initialDraft.body = body
      }
      draft = initialDraft
      if (firstProvider !== "")
        fetchProviderModels(firstProvider, false)
    } else if (section === "nodes") {
      draftName = ""
      selectedKey = "__new__"
      draft = { kind: "socket", socket: "", url: "", token_env: "", token: "" }
    } else if (section === "agents") {
      draftName = "new-agent"
      selectedKey = "__new__"
      draft = { depth: 1, model: allModelNames[0] || "", text: "" }
      if (agentPromptArea)
        agentPromptArea.text = ""
    }
    if (narrow)
      mobileDetail = true
  }

  function setDraftField(field, value) {
    const next = clone(draft)
    if (value === null || value === undefined || value === "")
      delete next[field]
    else
      next[field] = value
    draft = next
  }

  function saveConfig(configSection, itemName, value, fromName, doneCb) {
    if (!Omunculus.project || !Omunculus.socket) {
      statusError = "Select a project first."
      return
    }
    let path = "/v1/projects/" + encodeURIComponent(Omunculus.project) + "/config/" + encodeURIComponent(configSection)
    if (itemName !== null && itemName !== undefined && itemName !== "")
      path += "/" + encodeURIComponent(itemName)
    const isDelete = value === null
    const method = isDelete ? "DELETE" : "PUT"
    let body = null
    if (isDelete) {
      path += "?revision=" + encodeURIComponent(revision)
    } else {
      body = { revision: revision, value: value }
      if (fromName && fromName !== "" && fromName !== itemName)
        body.from = fromName
    }
    saving = true
    statusError = ""
    statusNotice = ""
    Omunculus.client.http.call(Omunculus.socket, method, path, body, false, () => {
      saving = false
      creatingNew = false
      statusNotice = isDelete ? ("Deleted " + (itemName || configSection)) : ("Saved " + (itemName || configSection))
      const sameSection = configSection === root.section || (configSection === "auth" && root.section === "providers")
      if (!isDelete && itemName && sameSection)
        selectedKey = itemName
      if (isDelete && sameSection)
        selectedKey = ""
      reloadAll()
      if (doneCb)
        doneCb()
    }, reason => {
      saving = false
      statusError = String(reason || "Server rejected config update")
    })
  }

  function savePolicySection() {
    const clean = clone(policyDraft)
    if (clean.budget) {
      const b = clean.budget
      const hasLimit = b.limit_usd !== undefined && b.limit_usd !== null && Number(b.limit_usd) > 0
      if (!hasLimit) {
        delete clean.budget
      } else {
        clean.budget = {
          limit_usd: Number(b.limit_usd),
          on_exceed: b.on_exceed === "fallback_local" ? "fallback_local" : "block"
        }
        if (b.warn_pct !== undefined && b.warn_pct !== null && String(b.warn_pct) !== "")
          clean.budget.warn_pct = Number(b.warn_pct)
        if (clean.budget.on_exceed === "fallback_local" && b.fallback_model)
          clean.budget.fallback_model = String(b.fallback_model)
      }
    }
    for (const numKey of ["max_retries", "max_reopens", "last_run_output_bytes", "tool_output_bytes", "memory_bytes", "media_bytes"]) {
      if (clean[numKey] === "" || clean[numKey] === null || clean[numKey] === undefined)
        delete clean[numKey]
      else
        clean[numKey] = Number(clean[numKey])
    }
    saveConfig("policy", null, clean, null)
  }

  function probeCurrentModel() {
    if (!Omunculus.socket || !draftName)
      return
    probingModel = true
    probeFailed = false
    probeOutput = ""
    Omunculus.client.http.command(Omunculus.socket, "model_test", { name: draftName, value: JSON.stringify(draft) }, output => {
      probingModel = false
      try {
        const res = JSON.parse(output)
        probeFailed = false
        probeOutput = "OK in " + ((res.ms || 0) / 1000).toFixed(2) + "s: " + String(res.reply || "").replace(/\s+/g, " ").slice(0, 140)
      } catch (e) {
        probeFailed = false
        probeOutput = String(output || "Probe completed")
      }
    }, reason => {
      probingModel = false
      probeFailed = true
      probeOutput = String(reason || "Model probe failed")
    })
  }

  function beginDeviceAuth(providerName) {
    if (!providerName || !Omunculus.project || !Omunculus.socket) {
      deviceAuthError = "Select a project and provider first."
      deviceAuthStatus = "failed"
      return
    }
    deviceAuthBusy = true
    deviceAuthError = ""
    deviceAuthStatus = "starting"
    deviceAuthSession = null
    conflictsApi.startDeviceAuth(Omunculus.socket, Omunculus.project, providerName, (ok, res) => {
      deviceAuthBusy = false
      if (ok) {
        deviceAuthSession = res
        deviceAuthStatus = "awaiting"
        deviceAuthError = ""
      } else {
        deviceAuthStatus = "failed"
        deviceAuthError = String(res || "Device authorization failed")
      }
    })
  }

  function activeServerEndpoint() {
    return String(Omunculus.socket || (Omunculus.client ? Omunculus.client.socket : "") || "").trim()
  }

  function saveNode() {
    const adminEndpoint = activeServerEndpoint()
    if (adminEndpoint === "") {
      statusError = "Connect to a local server first."
      return
    }
    const id = String(draftName || "").trim()
    const kind = String(draft.kind || "socket")
    const socketPath = String(draft.socket || "").trim()
    const urlStr = String(draft.url || "").trim()
    if (id === "") {
      statusError = "Node id is required."
      return
    }
    const payload = { id: id }
    if (kind === "http") {
      if (urlStr === "") {
        statusError = "Endpoint URL is required for HTTP nodes."
        return
      }
      payload.url = urlStr
      const tokenEnv = String(draft.token_env || "").trim()
      const tokenVal = String(draft.token || "").trim()
      if (tokenEnv !== "")
        payload.token_env = tokenEnv
      else if (tokenVal !== "")
        payload.token = tokenVal
    } else {
      if (socketPath === "") {
        statusError = "Unix socket path is required for local socket nodes."
        return
      }
      payload.socket = socketPath
    }
    saving = true
    statusError = ""
    statusNotice = ""
    Omunculus.client.http.call(adminEndpoint, "POST", "/v1/nodes", payload, false, () => {
      saving = false
      creatingNew = false
      selectedKey = id
      statusNotice = "Saved node " + id
      if (Omunculus.registry)
        Omunculus.registry.loadNodes()
    }, reason => {
      saving = false
      statusError = String(reason || "Server rejected node registration")
    })
  }

  function deleteNode(nodeId) {
    const adminEndpoint = activeServerEndpoint()
    const id = String(nodeId || "").trim()
    if (adminEndpoint === "" || id === "" || id === "__current__")
      return
    saving = true
    statusError = ""
    statusNotice = ""
    Omunculus.client.http.call(adminEndpoint, "DELETE", "/v1/nodes/" + encodeURIComponent(id), null, false, () => {
      saving = false
      creatingNew = false
      selectedKey = "__current__"
      statusNotice = "Removed node " + id
      if (Omunculus.registry)
        Omunculus.registry.loadNodes()
      ensureSelection()
    }, reason => {
      saving = false
      statusError = String(reason || "Could not remove node")
    })
  }

  function testNodeConnection(node, customKey) {
    if (!node)
      return
    const testKey = customKey || node.id || "__draft__"
    const endpoint = node.kind === "http" ? String(node.url || "").trim() : String(node.socket || "").trim()
    if (endpoint === "") {
      statusError = "Enter a socket path or endpoint URL first."
      return
    }
    const started = Date.now()
    const nextPending = Object.assign({}, nodeTests)
    nextPending[testKey] = { state: "testing", message: "Probing endpoint..." }
    nodeTests = nextPending
    Omunculus.client.http.call(endpoint, "GET", "/v1/identity", null, false, data => {
      const ms = Date.now() - started
      const next = Object.assign({}, nodeTests)
      const subj = data && data.subject ? String(data.subject) : "ok"
      next[testKey] = { state: "ok", message: "Reachable (" + ms + " ms · " + subj + ")" }
      nodeTests = next
    }, reason => {
      const next = Object.assign({}, nodeTests)
      next[testKey] = { state: "error", message: String(reason || "Unreachable") }
      nodeTests = next
    })
  }

  function setModelPrice(field, text) {
    const next = clone(draft)
    const p = Object.assign({ input: 0, output: 0, cache_write: 0, cache_read: 0 }, next.price || {})
    const trimmed = String(text || "").trim()
    if (trimmed === "") {
      p[field] = 0
    } else {
      const val = Number(trimmed)
      if (!isNaN(val) && val >= 0)
        p[field] = val
    }
    next.price = p
    draft = next
  }

  function addModelFallback(modelName) {
    if (!modelName || modelName === draftName)
      return
    const next = clone(draft)
    const list = Array.isArray(next.fallback) ? next.fallback.slice() : []
    if (!list.includes(modelName))
      list.push(modelName)
    next.fallback = list
    draft = next
  }

  function removeModelFallback(modelName) {
    const next = clone(draft)
    const list = (Array.isArray(next.fallback) ? next.fallback : []).filter(m => m !== modelName)
    if (list.length === 0)
      delete next.fallback
    else
      next.fallback = list
    draft = next
  }

  function normalizeCatalogUrl(url) {
    return String(url || "").trim().replace(/\/+$/, "").toLowerCase()
  }

  function catalogById(id) {
    const needle = String(id || "").trim().toLowerCase()
    if (needle === "" || !Array.isArray(providerCatalog))
      return null
    return providerCatalog.find(entry => entry && String(entry.id || "").toLowerCase() === needle) || null
  }

  function catalogByUrl(url) {
    const needle = normalizeCatalogUrl(url)
    if (needle === "" || !Array.isArray(providerCatalog))
      return null
    return providerCatalog.find(entry => entry && normalizeCatalogUrl(entry.url) === needle) || null
  }

  function catalogForProvider(providerName, providerTable) {
    return catalogByUrl(providerTable && providerTable.url) || catalogById(providerName)
  }

  function applyProviderTemplate(entry) {
    if (!entry)
      return
    draftName = String(entry.id || "")
    const nextDraft = {
      kind: String(entry.kind || "api_key"),
      url: String(entry.url || "")
    }
    if (nextDraft.kind === "api_key")
      nextDraft.key = entry.key_hint ? String(entry.key_hint) : ""
    draft = nextDraft
    statusNotice = ""
    statusError = ""
  }

  function resetCustomProvider() {
    draftName = ""
    draft = { kind: "api_key", key: "" }
    statusNotice = ""
    statusError = ""
  }

  function discoveredCacheKey(providerName, url) {
    const p = String(providerName || "").trim()
    if (p !== "")
      return "p:" + p
    return "u:" + normalizeCatalogUrl(url)
  }

  function fetchProviderModels(providerName, force) {
    const prov = String(providerName || "").trim()
    const url = String(draft.url || "").trim()
    if (prov === "" && url === "")
      return
    const key = discoveredCacheKey(prov, url)
    const existing = discoveredModelsByProvider[key]
    if (!force && existing && (existing.loading || (Array.isArray(existing.items) && existing.items.length > 0)))
      return
    if (!Omunculus.socket)
      return

    const loadingMap = Object.assign({}, discoveredModelsByProvider)
    loadingMap[key] = { loading: true, error: "", items: existing && existing.items ? existing.items : [] }
    discoveredModelsByProvider = loadingMap

    const reqArgs = { api: String(draft.api || "") }
    if (prov !== "") reqArgs.provider = prov
    if (url !== "") reqArgs.url = url

    Omunculus.client.http.command(Omunculus.socket, "providers", reqArgs, output => {
      const doneMap = Object.assign({}, discoveredModelsByProvider)
      try {
        const parsed = JSON.parse(output)
        const items = parsed && Array.isArray(parsed.models) ? parsed.models : []
        doneMap[key] = { loading: false, error: "", items: items }
      } catch (e) {
        doneMap[key] = { loading: false, error: "Invalid model catalog payload", items: [] }
      }
      discoveredModelsByProvider = doneMap
    }, reason => {
      const errMap = Object.assign({}, discoveredModelsByProvider)
      errMap[key] = { loading: false, error: String(reason || "Could not fetch /models"), items: [] }
      discoveredModelsByProvider = errMap
    })
  }

  function modelAliasFromId(modelId) {
    const raw = String(modelId || "").trim()
    if (raw === "")
      return "model"
    const seg = raw.split("/").pop() || raw
    return seg.toLowerCase().replace(/[:\s_]+/g, "-").replace(/[^a-z0-9.-]/g, "") || "model"
  }

  function applyModelProvider(providerName) {
    const next = clone(draft)
    if (!providerName)
      delete next.provider
    else
      next.provider = providerName
    if (creatingNew && providerName) {
      const tpl = catalogForProvider(providerName, (doc.auth || {})[providerName])
      if (tpl) {
        if (tpl.default_api)
          next.api = tpl.default_api
        if (next.api === "anthropic-messages") {
          if (!next.body || typeof next.body !== "object")
            next.body = {}
          if (!next.body.max_tokens)
            next.body.max_tokens = (tpl.default_body && tpl.default_body.max_tokens) || 16384
        }
      }
    }
    modelDiscoveryFilter = ""
    draft = next
    if (providerName)
      fetchProviderModels(providerName, false)
  }

  function applyDiscoveredModel(modelId) {
    const idStr = String(modelId || "").trim()
    if (idStr === "")
      return
    const next = clone(draft)
    next.model = idStr
    if (!next.timeout_ms)
      next.timeout_ms = 120000
    if (next.stream === undefined)
      next.stream = true
    if (next.api === "anthropic-messages") {
      if (!next.body || typeof next.body !== "object")
        next.body = {}
      if (!next.body.max_tokens) {
        const tpl = catalogForProvider(next.provider, (doc.auth || {})[next.provider])
        next.body.max_tokens = (tpl && tpl.default_body && tpl.default_body.max_tokens) || 16384
      }
    }
    draft = next
    if (creatingNew || draftName === "" || draftName === "new-model")
      draftName = modelAliasFromId(idStr)
    statusNotice = ""
    statusError = ""
  }

  function setModelMaxTokens(rawText) {
    const next = clone(draft)
    const trimmed = String(rawText || "").trim()
    const parsed = Number(trimmed)
    if (trimmed === "" || isNaN(parsed) || parsed <= 0) {
      if (next.body && typeof next.body === "object") {
        delete next.body.max_tokens
        if (Object.keys(next.body).length === 0)
          delete next.body
      }
    } else {
      if (!next.body || typeof next.body !== "object")
        next.body = {}
      next.body.max_tokens = Math.floor(parsed)
    }
    draft = next
  }

  function updateWorkflowStep(idx, key, val) {
    const next = clone(draft)
    const steps = Array.isArray(next.steps) ? next.steps.slice() : []
    if (!steps[idx])
      return
    if (val === null || val === undefined || (Array.isArray(val) && val.length === 0))
      delete steps[idx][key]
    else
      steps[idx][key] = val
    next.steps = steps
    draft = next
  }

  function moveWorkflowStep(idx, delta) {
    const next = clone(draft)
    const steps = Array.isArray(next.steps) ? next.steps.slice() : []
    const target = idx + delta
    if (target < 0 || target >= steps.length)
      return
    const item = steps.splice(idx, 1)[0]
    steps.splice(target, 0, item)
    next.steps = steps
    draft = next
  }

  function removeWorkflowStep(idx) {
    const next = clone(draft)
    next.steps = (Array.isArray(next.steps) ? next.steps : []).filter((_, i) => i !== idx)
    draft = next
  }

  function addWorkflowStep() {
    const next = clone(draft)
    const steps = Array.isArray(next.steps) ? next.steps.slice() : []
    steps.push({ name: "stage_" + (steps.length + 1), agent: allAgentNames[0] || "" })
    next.steps = steps
    draft = next
  }

  function setPolicyField(field, value) {
    const next = clone(policyDraft)
    if (value === "" || value === null || value === undefined)
      delete next[field]
    else
      next[field] = value
    policyDraft = next
  }

  function setBudgetField(field, value) {
    const next = clone(policyDraft)
    if (!next.budget || typeof next.budget !== "object")
      next.budget = {}
    if (value === "" || value === null || value === undefined)
      delete next.budget[field]
    else
      next.budget[field] = value
    policyDraft = next
  }

  function parseCsv(text) {
    return String(text || "").split(",").map(s => s.trim()).filter(Boolean)
  }

  ConflictsClient {
    id: fallbackConflicts
    http: Omunculus.client.http
  }

  AgentImages {
    id: agentImages
    http: Omunculus.client.http
    socket: Omunculus.socket
    base: Omunculus.project !== "" ? ("/v1/projects/" + Omunculus.project) : ""
    agents: root.fullSetup && Array.isArray(root.fullSetup.agents) ? root.fullSetup.agents : []
  }

  Connections {
    target: Omunculus
    ignoreUnknownSignals: true
    function onProjectChanged() { root.reloadAll() }
    function onSetupChanged() {
      if (!root.loadingSetup) {
        root.fullSetup = Omunculus.setup
        root.syncPolicyDrafts()
        root.ensureSelection()
        root.applyPendingTarget()
      }
    }
    function onPendingSettingsTargetChanged() { root.applyPendingTarget() }
  }

  Connections {
    target: Omunculus.talk
    function onDeviceAuthReceived(payload) {
      if (!payload)
        return
      const st = String(payload.status || payload.state || "").toLowerCase()
      if (st === "authorized" || st === "completed" || st === "ok") {
        root.deviceAuthStatus = "authorized"
        root.deviceAuthError = ""
      } else if (st === "error" || st === "failed" || st === "expired" || st === "denied") {
        root.deviceAuthStatus = "failed"
        root.deviceAuthError = String(payload.message || payload.error || st)
      } else if (payload.user_code || payload.verification_uri) {
        root.deviceAuthSession = Object.assign({}, root.deviceAuthSession || {}, payload)
        root.deviceAuthStatus = "awaiting"
      }
    }
  }

  Component.onCompleted: {
    reloadAll()
    ensureSelection()
    applyPendingTarget()
  }

  color: Theme.canvas

  // Reusable small pill badge inside SettingsWorkbench.
  component BadgePill: Rectangle {
    id: pill
    property string text: ""
    property color tone: Theme.dim
    implicitWidth: pillLbl.implicitWidth + Theme.space.gap
    implicitHeight: Theme.size.mark + Theme.space.row
    radius: Theme.radius.tag
    color: Qt.alpha(tone, 0.14)
    border.color: Qt.alpha(tone, 0.4)
    border.width: 1
    Label {
      id: pillLbl
      anchors.centerIn: parent
      text: pill.text
      color: pill.tone
      font.pixelSize: Theme.type.header.size
      font.letterSpacing: Theme.type.header.tracking
      font.bold: true
    }
  }

  // Reusable inspector fact line.
  component FactLine: RowLayout {
    id: fact
    property string key: ""
    property string val: ""
    property color tone: Theme.foreground
    Layout.fillWidth: true
    spacing: Theme.space.gap
    Label {
      text: fact.key.toUpperCase()
      color: Theme.dim
      font.pixelSize: Theme.type.header.size
      font.letterSpacing: Theme.type.header.tracking
    }
    Label {
      Layout.fillWidth: true
      Layout.minimumWidth: 0
      text: fact.val !== "" ? fact.val : "—"
      color: fact.val !== "" ? fact.tone : Theme.faint
      font.pixelSize: Theme.type.log.size
      elide: Text.ElideRight
      horizontalAlignment: Text.AlignRight
    }
  }

  // Reusable labeled control wrapper sharing Field's Caption baseline and input centerline.
  component LabeledControl: ColumnLayout {
    id: ctrl
    property string label: ""
    default property alias content: ctrlRow.data
    spacing: Theme.space.tight
    Layout.alignment: Qt.AlignTop

    Caption {
      visible: ctrl.label !== ""
      text: ctrl.label.toUpperCase()
    }
    RowLayout {
      id: ctrlRow
      Layout.fillWidth: true
      Layout.minimumHeight: root.fieldControlHeight
      spacing: Theme.space.tight
    }
  }

  ColumnLayout {
    anchors.fill: parent
    spacing: 0

    // Slim workbench utility strip (Header above already displays Settings + active project)
    Rectangle {
      Layout.fillWidth: true
      implicitHeight: Theme.size.strip
      color: Theme.rail

      RowLayout {
        anchors { fill: parent; leftMargin: Theme.space.inset; rightMargin: Theme.space.inset }
        spacing: Theme.space.gap

        BadgePill {
          visible: root.revision !== "" && !root.narrow
          Layout.alignment: Qt.AlignVCenter
          text: "REV " + root.revision.slice(0, 8)
          tone: Theme.dim
        }
        Item { Layout.fillWidth: true }

        Chip {
          Layout.alignment: Qt.AlignVCenter
          tonal: true
          icon: "play"
          text: root.loadingSetup ? "SYNCING" : "RELOAD"
          tip: "reload project config and nodes"
          onClicked: root.reloadAll()
        }
        Chip {
          visible: !root.narrow && root.width >= 1180
          Layout.alignment: Qt.AlignVCenter
          tonal: true
          text: "INSPECTOR"
          checked: root.inspectorOpen
          onClicked: root.inspectorOpen = !root.inspectorOpen
        }
      }

      Rectangle {
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: 1
        color: Theme.rim
      }
    }

    // Mobile/Narrow horizontal 9-section switcher strip
    Rectangle {
      visible: root.narrow
      Layout.fillWidth: true
      implicitHeight: Theme.size.strip + Theme.space.tight
      color: Theme.surface

      Flickable {
        anchors { fill: parent; leftMargin: Theme.space.gap; rightMargin: Theme.space.gap }
        contentWidth: mobileSectionRow.implicitWidth
        contentHeight: height
        clip: true
        flickableDirection: Flickable.HorizontalFlick
        boundsBehavior: Flickable.StopAtBounds

        Row {
          id: mobileSectionRow
          anchors.verticalCenter: parent.verticalCenter
          spacing: Theme.space.tight

          Repeater {
            model: root.sections
            delegate: Chip {
              required property var modelData
              tonal: true
              icon: modelData.icon
              text: modelData.shortLabel
              checked: root.section === modelData.key
              onClicked: root.selectSection(modelData.key)
            }
          }
        }
      }

      Rectangle {
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: 1
        color: Theme.rim
      }
    }

    // Main 4-Column Obsidian Split Body
    RowLayout {
      Layout.fillWidth: true
      Layout.fillHeight: true
      spacing: 0

      // COLUMN 1: Grouped 9 Settings Sections Navigation Rail (Desktop / Medium)
      Rectangle {
        visible: !root.narrow
        Layout.fillHeight: true
        Layout.preferredWidth: Math.round(Math.min(220, Math.max(188, root.width * 0.15)))
        color: Theme.rail

        ColumnLayout {
          anchors { fill: parent; topMargin: Theme.space.inset; bottomMargin: Theme.space.inset; leftMargin: Theme.space.tight; rightMargin: Theme.space.tight }
          spacing: Theme.space.row

          ScrollPage {
            id: navScroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            contentWidth: width
            contentHeight: navGroupsCol.implicitHeight + Theme.space.tight
            flickableDirection: Flickable.VerticalFlick

            ColumnLayout {
              id: navGroupsCol
              width: navScroll.width
              spacing: Theme.space.row

              Repeater {
                model: root.sectionGroups
                delegate: ColumnLayout {
                  id: navGroup
                  required property int index
                  required property var modelData
                  Layout.fillWidth: true
                  Layout.topMargin: navGroup.index === 0 ? 0 : Theme.space.gap
                  spacing: Theme.space.row

                  Item {
                    Layout.fillWidth: true
                    implicitHeight: Theme.size.controlDense

                    Label {
                      anchors { left: parent.left; right: parent.right; leftMargin: Theme.space.gap; rightMargin: Theme.space.gap; verticalCenter: parent.verticalCenter }
                      text: navGroup.modelData.title
                      color: Theme.faint
                      font.pixelSize: Theme.type.header.size
                      font.letterSpacing: Theme.type.section.tracking
                      elide: Text.ElideRight
                    }
                  }

                  Repeater {
                    model: navGroup.modelData.items
                    delegate: Rectangle {
                      id: navRow
                      required property var modelData
                      readonly property bool active: root.section === modelData.key

                      Layout.fillWidth: true
                      implicitHeight: Theme.size.strip
                      radius: Theme.radius.ctrl
                      color: active ? Theme.active : (navMouse.containsMouse ? Theme.surface : "transparent")
                      border.color: active ? Theme.rim : "transparent"
                      border.width: 1

                      RowLayout {
                        anchors { fill: parent; leftMargin: Theme.space.gap; rightMargin: Theme.space.gap }
                        spacing: Theme.space.gap

                        Icon {
                          Layout.alignment: Qt.AlignVCenter
                          name: navRow.modelData.icon
                          size: Theme.type.body.size
                          color: navRow.active ? Theme.primary : Theme.dim
                        }
                        Label {
                          Layout.fillWidth: true
                          Layout.minimumWidth: 0
                          Layout.alignment: Qt.AlignVCenter
                          text: navRow.modelData.label
                          color: navRow.active ? Theme.foreground : Theme.dim
                          font.bold: navRow.active
                          font.pixelSize: Theme.type.log.size
                          elide: Text.ElideRight
                        }
                      }

                      MouseArea {
                        id: navMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.selectSection(navRow.modelData.key)
                      }
                    }
                  }
                }
              }
            }
          }

          Label {
            Layout.fillWidth: true
            Layout.leftMargin: Theme.space.gap
            Layout.rightMargin: Theme.space.gap
            text: Omunculus.connected ? "SERVER CONNECTED" : "SERVER OFFLINE"
            color: Omunculus.connected ? Theme.success : Theme.warning
            font.pixelSize: Theme.type.header.size
            font.letterSpacing: Theme.type.header.tracking
            elide: Text.ElideRight
          }
        }

        Rectangle {
          anchors { top: parent.top; bottom: parent.bottom; right: parent.right }
          width: 1
          color: Theme.rim
        }
      }

      // COLUMN 2: Master List of Items in Active Section
      Rectangle {
        id: masterColumn
        visible: !root.narrow || !root.mobileDetail
        Layout.fillHeight: true
        Layout.fillWidth: root.narrow
        Layout.preferredWidth: root.narrow ? -1 : Math.round(Math.min(380, Math.max(300, root.width * 0.27)))
        color: Theme.surface

        ColumnLayout {
          anchors.fill: parent
          spacing: 0

          ColumnLayout {
            Layout.fillWidth: true
            Layout.topMargin: Theme.space.inset
            Layout.bottomMargin: Theme.space.gap
            Layout.leftMargin: Theme.space.inset
            Layout.rightMargin: Theme.space.inset
            spacing: Theme.space.gap

            RowLayout {
              Layout.fillWidth: true
              spacing: Theme.space.tight
              Label {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.alignment: Qt.AlignVCenter
                text: (root.sections.find(s => s.key === root.section) || { label: "" }).label.toUpperCase()
                color: Theme.foreground
                font.bold: true
                font.pixelSize: Theme.type.meta.size
                font.letterSpacing: Theme.type.meta.tracking
                elide: Text.ElideRight
              }
              Label {
                Layout.alignment: Qt.AlignVCenter
                text: String(root.masterItems.length)
                color: Theme.faint
                font.pixelSize: Theme.type.header.size
              }
            }

            TraceButton {
              visible: root.sectionSupportsAdd
              Layout.fillWidth: true
              maximumWidth: Infinity
              role: "primary"
              dense: true
              icon: "plus"
              text: root.addButtonLabel
              enabled: Omunculus.canWrite || root.section === "projects" || (root.section === "nodes" && root.activeServerEndpoint() !== "")
              onClicked: root.startNewItem()
            }

            // Category filter pills for Tools, MCP & Skills
            Flow {
              visible: root.section === "tools"
              Layout.fillWidth: true
              spacing: Theme.space.line
              Repeater {
                model: [
                  { key: "all", label: "ALL" },
                  { key: "tools", label: "TOOLS" },
                  { key: "mcp", label: "MCP" },
                  { key: "skills", label: "SKILLS" }
                ]
                delegate: Chip {
                  required property var modelData
                  tonal: true
                  text: modelData.label
                  checked: root.toolCategory === modelData.key
                  onClicked: root.toolCategory = modelData.key
                }
              }
            }

            FilterBox {
              Layout.fillWidth: true
              dense: true
              placeholderText: "Filter " + root.section + "..."
              onApplied: value => root.listQuery = value
            }
          }

          Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: Theme.rim }

          ListView {
            id: masterList
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            clip: true
            spacing: Theme.space.row
            topMargin: Theme.space.tight
            bottomMargin: Theme.space.tight
            leftMargin: Theme.space.tight
            rightMargin: Theme.space.tight
            boundsBehavior: Flickable.StopAtBounds
            model: root.masterItems

            delegate: Rectangle {
              id: masterCard
              required property var modelData
              readonly property bool picked: !root.creatingNew && root.selectedKey === modelData.key

              width: Math.max(0, masterList.width - Theme.space.tight * 2)
              implicitHeight: Theme.size.masterCard
              height: implicitHeight
              radius: Theme.radius.card
              color: picked ? Theme.active : (cardArea.containsMouse ? Theme.elevated : "transparent")
              border.color: picked ? Theme.rimStrong : (cardArea.containsMouse ? Theme.rim : "transparent")
              border.width: 1

              RowLayout {
                anchors { fill: parent; leftMargin: Theme.space.gap; rightMargin: Theme.space.gap }
                spacing: Theme.space.gap

                Portrait {
                  visible: root.section === "agents" && !!masterCard.modelData.agentName
                  Layout.alignment: Qt.AlignVCenter
                  Layout.preferredWidth: Theme.size.avatarSm
                  Layout.preferredHeight: Theme.size.avatarSm
                  agent: masterCard.modelData.agentName || ""
                  source: masterCard.modelData.agentName ? agentImages.source(masterCard.modelData.agentName) : ""
                  tone: masterCard.modelData.tone || Theme.dim
                  framed: true
                }

                ColumnLayout {
                  Layout.fillWidth: true
                  Layout.minimumWidth: 0
                  Layout.alignment: Qt.AlignVCenter
                  spacing: Theme.space.row

                  RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space.tight
                    Label {
                      Layout.fillWidth: true
                      Layout.minimumWidth: 0
                      Layout.alignment: Qt.AlignVCenter
                      text: masterCard.modelData.title
                      color: Theme.foreground
                      font.bold: masterCard.picked
                      font.pixelSize: Theme.type.body.size
                      elide: Text.ElideRight
                    }
                    BadgePill {
                      Layout.alignment: Qt.AlignVCenter
                      text: masterCard.modelData.badge
                      tone: masterCard.modelData.tone || Theme.dim
                    }
                  }

                  Label {
                    Layout.fillWidth: true
                    text: masterCard.modelData.subtitle
                    color: Theme.dim
                    font.pixelSize: Theme.type.log.size
                    elide: Text.ElideRight
                  }
                }
              }

              MouseArea {
                id: cardArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.pickItem(masterCard.modelData.key)
              }
            }

            Label {
              anchors.centerIn: parent
              visible: masterList.count === 0
              width: parent.width - Theme.space.page * 2
              horizontalAlignment: Text.AlignHCenter
              wrapMode: Text.WordWrap
              text: root.section === "nodes" ? "No nodes connected. Click NEW NODE to register a same-host or remote node."
                : root.section === "secrets" ? "No secrets configured. Click NEW SECRET to bind an omapass entry or $ENV variable."
                : "No items in this section."
              color: Theme.dim
              font.pixelSize: Theme.type.log.size
            }
          }
        }

        Rectangle {
          visible: !root.narrow
          anchors { top: parent.top; bottom: parent.bottom; right: parent.right }
          width: 1
          color: Theme.rim
        }
      }

      // COLUMN 3: Detail Editor Workbench
      Item {
        visible: !root.narrow || root.mobileDetail
        Layout.fillWidth: true
        Layout.fillHeight: true

        ColumnLayout {
          anchors.fill: parent
          spacing: 0

          // Narrow mobile back bar
          Rectangle {
            visible: root.narrow
            Layout.fillWidth: true
            implicitHeight: Theme.size.strip
            color: Theme.rail

            RowLayout {
              anchors { fill: parent; leftMargin: Theme.space.gap; rightMargin: Theme.space.gap }
              spacing: Theme.space.gap
              Chip {
                tonal: true
                icon: "chevron-left"
                text: "LIST"
                onClicked: root.mobileDetail = false
              }
              Label {
                Layout.fillWidth: true
                text: root.creatingNew ? ("NEW " + root.section.toUpperCase()) : (root.selectedKey || root.section).toUpperCase()
                color: Theme.foreground
                font.bold: true
                font.pixelSize: Theme.type.meta.size
                elide: Text.ElideRight
              }
            }

            Rectangle {
              anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
              height: 1
              color: Theme.rim
            }
          }

          // Status notice / error banner
          Rectangle {
            visible: root.statusError !== "" || root.statusNotice !== ""
            Layout.fillWidth: true
            implicitHeight: Math.max(Theme.size.controlDense, statusRow.implicitHeight) + Theme.space.gap * 2
            color: root.statusError !== "" ? Qt.alpha(Theme.error, 0.12) : Qt.alpha(Theme.success, 0.12)

            RowLayout {
              id: statusRow
              anchors {
                left: parent.left
                right: parent.right
                verticalCenter: parent.verticalCenter
                leftMargin: Theme.space.inset
                rightMargin: Theme.space.inset
              }
              spacing: Theme.space.gap
              Label {
                id: statusLbl
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: root.statusError !== "" ? root.statusError : root.statusNotice
                color: root.statusError !== "" ? Theme.error : Theme.success
                font.pixelSize: Theme.type.log.size
                wrapMode: Text.WordWrap
              }
              IconButton {
                name: "close"
                quiet: true
                onClicked: { root.statusError = ""; root.statusNotice = "" }
              }
            }
          }

          ScrollPage {
            id: editorScroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0
            contentWidth: width
            contentHeight: editorCol.implicitHeight + Theme.space.page * 2
            flickableDirection: Flickable.VerticalFlick

            ColumnLayout {
              id: editorCol
              x: Theme.space.page
              y: Theme.space.page
              width: Math.min(Math.max(0, editorScroll.width - Theme.space.page * 2), 820)
              spacing: Theme.space.block

              // ============================================================
              // SECTION 1: WORKFLOWS
              // ============================================================
              ColumnLayout {
                visible: root.section === "workflows"
                Layout.fillWidth: true
                spacing: Theme.space.block

                Kicker { Layout.fillWidth: true; text: root.creatingNew ? "NEW WORKFLOW" : "WORKFLOW STAGES"; tone: Theme.primary }

                Field {
                  Layout.fillWidth: true
                  label: "workflow name"
                  value: root.draftName
                  placeholder: "release-pipeline"
                  onEdited: text => root.draftName = text.trim()
                }

                // Stage cards
                Repeater {
                  model: root.section === "workflows" && Array.isArray(root.draft.steps) ? root.draft.steps.length : 0
                  delegate: Rectangle {
                    id: stageCard
                    required property int index
                    readonly property var stepData: (root.draft.steps || [])[index] || ({})

                    Layout.fillWidth: true
                    implicitHeight: stageCol.implicitHeight + Theme.space.inset * 2
                    radius: Theme.radius.card
                    color: Theme.surface
                    border.color: Theme.rim
                    border.width: 1
                    clip: true

                    ColumnLayout {
                      id: stageCol
                      anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.inset }
                      spacing: Theme.space.gap

                      RowLayout {
                        Layout.fillWidth: true
                        spacing: Theme.space.gap
                        Item {
                          Layout.alignment: Qt.AlignBottom
                          implicitWidth: stageBadge.implicitWidth
                          implicitHeight: root.fieldControlHeight
                          BadgePill {
                            id: stageBadge
                            anchors.verticalCenter: parent.verticalCenter
                            text: String(stageCard.index + 1).padStart(2, "0")
                            tone: Theme.primary
                          }
                        }
                        Field {
                          Layout.fillWidth: true
                          Layout.minimumWidth: 0
                          Layout.alignment: Qt.AlignBottom
                          label: "stage"
                          value: stageCard.stepData.name || ""
                          placeholder: "implement"
                          onEdited: text => root.updateWorkflowStep(stageCard.index, "name", text)
                        }
                        RowLayout {
                          Layout.alignment: Qt.AlignBottom
                          Layout.minimumHeight: root.fieldControlHeight
                          spacing: Theme.space.tight
                          IconButton {
                            Layout.alignment: Qt.AlignVCenter
                            name: "chevron-up"
                            enabled: stageCard.index > 0
                            tip: "move stage up"
                            onClicked: root.moveWorkflowStep(stageCard.index, -1)
                          }
                          IconButton {
                            Layout.alignment: Qt.AlignVCenter
                            name: "chevron-down"
                            enabled: stageCard.index < ((root.draft.steps || []).length - 1)
                            tip: "move stage down"
                            onClicked: root.moveWorkflowStep(stageCard.index, 1)
                          }
                          IconButton {
                            Layout.alignment: Qt.AlignVCenter
                            name: "trash"
                            tone: Theme.error
                            tip: "remove stage"
                            onClicked: root.removeWorkflowStep(stageCard.index)
                          }
                        }
                      }

                      GridLayout {
                        Layout.fillWidth: true
                        columns: editorCol.width < 460 ? 1 : 2
                        columnSpacing: Theme.space.gap
                        rowSpacing: Theme.space.gap

                        LabeledControl {
                          Layout.fillWidth: true
                          label: "agent"
                          Dropdown {
                            Layout.fillWidth: true
                            Layout.alignment: Qt.AlignVCenter
                            options: root.allAgentNames
                            current: stageCard.stepData.agent || ""
                            label: stageCard.stepData.agent || "PICK AGENT"
                            onPicked: agent => root.updateWorkflowStep(stageCard.index, "agent", agent)
                          }
                        }

                        Field {
                          Layout.fillWidth: true
                          Layout.alignment: Qt.AlignTop
                          label: "deny in stage (comma-separated)"
                          value: Array.isArray(stageCard.stepData.deny) ? stageCard.stepData.deny.join(", ") : ""
                          placeholder: "shell, network"
                          onEdited: text => root.updateWorkflowStep(stageCard.index, "deny", root.parseCsv(text))
                        }
                      }
                    }
                  }
                }

                Flow {
                  Layout.fillWidth: true
                  spacing: Theme.space.gap
                  TraceButton {
                    role: "action"
                    dense: true
                    icon: "plus"
                    text: "ADD STAGE"
                    onClicked: root.addWorkflowStep()
                  }
                  TraceButton {
                    role: "primary"
                    dense: true
                    icon: "check"
                    text: "SAVE WORKFLOW"
                    sending: root.saving
                    enabled: root.draftName !== "" && !root.saving
                    onClicked: root.saveConfig("workflows", root.draftName, root.draft, root.creatingNew ? null : root.originalName)
                  }
                  TraceButton {
                    visible: !root.creatingNew && root.originalName !== "" && !!(root.doc.workflows || {})[root.originalName]
                    role: "guarded"
                    dense: true
                    icon: "trash"
                    text: "DELETE"
                    enabled: !root.saving
                    onClicked: root.saveConfig("workflows", root.originalName, null, null)
                  }
                }
              }

              // ============================================================
              // SECTION: TOOLS, MCP & SKILLS
              // ============================================================
              ColumnLayout {
                id: toolsSection
                visible: root.section === "tools"
                Layout.fillWidth: true
                spacing: Theme.space.block

                readonly property var activeEntry: root.masterItems.find(i => i.key === root.selectedKey) || null

                Kicker {
                  Layout.fillWidth: true
                  text: "TOOL / MCP / SKILL INSPECTOR"
                  tone: Theme.primary
                }

                // Tool / MCP / Skill detail card
                Rectangle {
                  visible: toolsSection.activeEntry !== null
                  Layout.fillWidth: true
                  implicitHeight: toolDetailCol.implicitHeight + Theme.space.inset * 2
                  radius: Theme.radius.card
                  color: Theme.surface
                  border.color: Theme.rim
                  border.width: 1

                  ColumnLayout {
                    id: toolDetailCol
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.inset }
                    spacing: Theme.space.gap

                    RowLayout {
                      Layout.fillWidth: true
                      spacing: Theme.space.gap
                      Label {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.alignment: Qt.AlignVCenter
                        text: root.draft.name || (root.selectedKey.replace(/^(tool|skill|mcp):/, ""))
                        color: Theme.foreground
                        font.bold: true
                        font.pixelSize: Theme.type.cardBody.size
                        elide: Text.ElideRight
                      }
                      BadgePill {
                        Layout.alignment: Qt.AlignVCenter
                        text: String(root.draft.kind || (root.selectedKey.startsWith("mcp:") ? "mcp" : "tool")).toUpperCase()
                        tone: Theme.primary
                      }
                    }

                    Label {
                      visible: !!root.draft.description
                      Layout.fillWidth: true
                      text: String(root.draft.description || "")
                      color: Theme.dim
                      font.pixelSize: Theme.type.body.size
                      wrapMode: Text.WordWrap
                    }

                    // Scope & policy badges
                    Flow {
                      Layout.fillWidth: true
                      spacing: Theme.space.tight
                      BadgePill {
                        text: root.draft.trigger ? ("TRIGGER: " + String(root.draft.trigger).toUpperCase()) : "SCOPE: PROJECT"
                        tone: Theme.secondary
                      }
                      Repeater {
                        model: Array.isArray(root.draft.groups) ? root.draft.groups : []
                        delegate: BadgePill {
                          required property string modelData
                          text: "GROUP: " + modelData.toUpperCase()
                          tone: Theme.dim
                        }
                      }
                      Repeater {
                        model: Array.isArray(root.draft.tags) ? root.draft.tags : []
                        delegate: BadgePill {
                          required property string modelData
                          text: modelData.toUpperCase()
                          tone: Theme.magenta
                        }
                      }
                      BadgePill {
                        visible: !!root.draft.protocol_version
                        text: "PROTOCOL " + String(root.draft.protocol_version || "")
                        tone: Theme.primary
                      }
                    }

                    // Command preview for MCP servers
                    Rectangle {
                      visible: Array.isArray(root.draft.command) && root.draft.command.length > 0
                      Layout.fillWidth: true
                      implicitHeight: mcpCmdLbl.implicitHeight + Theme.space.gap * 2
                      radius: Theme.radius.ctrl
                      color: Theme.canvas
                      border.color: Theme.rim
                      border.width: 1
                      Label {
                        id: mcpCmdLbl
                        anchors { fill: parent; margins: Theme.space.gap }
                        text: Array.isArray(root.draft.command) ? root.draft.command.join(" ") : ""
                        color: Theme.foreground
                        font.pixelSize: Theme.type.log.size
                        wrapMode: Text.WrapAnywhere
                      }
                    }

                    // Quick secret binding picker for tool/MCP secrets
                    Kicker { Layout.fillWidth: true; text: "SECRET BINDING"; tone: Theme.dim }
                    SecretPicker {
                      Layout.fillWidth: true
                      compact: true
                      uri: {
                        const secMap = doc.secrets || {}
                        const name = root.draft.name || ""
                        const entry = secMap[name]
                        if (typeof entry === "string") return entry
                        if (entry && (entry.key || entry.uri)) return String(entry.key || entry.uri)
                        return ""
                      }
                      entries: root.secretEntries
                      onSelected: chosen => {
                        const target = root.draft.name || root.selectedKey.replace(/^(tool|skill|mcp):/, "")
                        if (target !== "")
                          root.saveConfig("secrets", target, { key: String(chosen || "").trim() }, null)
                      }
                    }
                  }
                }
              }

              // ============================================================
              // SECTION 3: PROVIDERS & AUTH (WITH OAUTH DEVICE LOGIN!)
              // ============================================================
              ColumnLayout {
                visible: root.section === "providers"
                Layout.fillWidth: true
                spacing: Theme.space.block

                Kicker { Layout.fillWidth: true; text: root.creatingNew ? "NEW AUTH PROVIDER" : "PROVIDER CONFIGURATION"; tone: Theme.primary }

                ColumnLayout {
                  visible: root.creatingNew
                  Layout.fillWidth: true
                  spacing: Theme.space.tight

                  RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space.tight
                    Caption {
                      Layout.fillWidth: true
                      Layout.minimumWidth: 0
                      Layout.alignment: Qt.AlignVCenter
                      text: "PROVIDER TEMPLATES"
                    }
                    Chip {
                      Layout.alignment: Qt.AlignVCenter
                      tonal: true
                      text: root.loadingProviders ? "SCANNING..." : "REFRESH"
                      enabled: !root.loadingProviders && !!Omunculus.socket
                      onClicked: root.reloadProviderCatalog()
                    }
                  }

                  Flow {
                    Layout.fillWidth: true
                    spacing: Theme.space.tight
                    Repeater {
                      model: Array.isArray(root.providerCatalog) ? root.providerCatalog : []
                      delegate: Chip {
                        required property var modelData
                        readonly property var matchedUrlTpl: typeof root.draft.url === "string" && root.draft.url !== "" ? root.catalogByUrl(root.draft.url) : null
                        text: modelData.detected ? (modelData.label + " · LIVE") : String(modelData.label || modelData.id || "")
                        checked: root.draftName.toLowerCase() === String(modelData.id || "").toLowerCase() || !!(matchedUrlTpl && matchedUrlTpl.id === modelData.id)
                        onClicked: root.applyProviderTemplate(modelData)
                      }
                    }
                    Chip {
                      text: "Custom"
                      checked: !root.catalogById(root.draftName) && !(typeof root.draft.url === "string" && root.draft.url !== "" && root.catalogByUrl(root.draft.url))
                      onClicked: root.resetCustomProvider()
                    }
                  }
                }

                Field {
                  Layout.fillWidth: true
                  label: "provider id"
                  value: root.draftName
                  placeholder: "openai"
                  onEdited: text => root.draftName = text.trim()
                }

                Field {
                  Layout.fillWidth: true
                  label: "endpoint url"
                  value: typeof root.draft.url === "string" ? root.draft.url : ""
                  placeholder: "https://api.openai.com/v1 or http://127.0.0.1:11434/v1"
                  onEdited: text => root.setDraftField("url", text.trim() === "" ? null : text.trim())
                }

                ColumnLayout {
                  Layout.fillWidth: true
                  spacing: Theme.space.tight
                  Caption { text: "AUTH KIND" }
                  Flow {
                    Layout.fillWidth: true
                    spacing: Theme.space.tight
                    Repeater {
                      model: ["api_key", "oauth-device", "oauth-code", "tool", "none"]
                      delegate: Chip {
                        required property string modelData
                        text: modelData.toUpperCase()
                        checked: (root.draft.kind || "api_key") === modelData
                        onClicked: root.setDraftField("kind", modelData)
                      }
                    }
                  }
                }

                Label {
                  visible: root.draft.kind === "none"
                  Layout.fillWidth: true
                  wrapMode: Text.WordWrap
                  text: "No credentials sent — ideal for local endpoints such as Ollama or vLLM."
                  color: Theme.dim
                  font.pixelSize: Theme.type.log.size
                }

                // API key binding via SecretPicker + direct ref
                ColumnLayout {
                  visible: (root.draft.kind || "api_key") === "api_key"
                  Layout.fillWidth: true
                  spacing: Theme.space.block

                  ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space.tight
                    Caption { text: "CREDENTIAL REFERENCE" }
                    SecretPicker {
                      Layout.fillWidth: true
                      uri: typeof root.draft.key === "string" ? root.draft.key : ""
                      entries: root.secretEntries
                      onSelected: chosen => root.setDraftField("key", chosen)
                    }
                  }

                  Field {
                    Layout.fillWidth: true
                    label: "key expression (omapass://<account>, $ENV, !command, or empty for stored login)"
                    value: typeof root.draft.key === "string" ? root.draft.key : ""
                    placeholder: "omapass://openai or $OPENAI_API_KEY"
                    onEdited: text => root.setDraftField("key", text.trim())
                  }

                  Label {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: "omapass://<account> resolves natively outside the sandbox via omapass — secret values are never written to config."
                    color: typeof root.draft.key === "string" && root.draft.key.startsWith("omapass://") ? Theme.success : Theme.dim
                    font.pixelSize: Theme.type.log.size
                  }
                }

                // OAuth fields
                ColumnLayout {
                  visible: root.draft.kind === "oauth-device" || root.draft.kind === "oauth-code"
                  Layout.fillWidth: true
                  spacing: Theme.space.gap

                  Field {
                    Layout.fillWidth: true
                    label: "client_id"
                    value: String(root.draft.client_id || "")
                    placeholder: "oauth-client-id"
                    onEdited: text => root.setDraftField("client_id", text.trim())
                  }
                  Field {
                    visible: root.draft.kind === "oauth-device"
                    Layout.fillWidth: true
                    label: "device_url"
                    value: String(root.draft.device_url || "")
                    placeholder: "https://provider.example/oauth/device/code"
                    onEdited: text => root.setDraftField("device_url", text.trim())
                  }
                  Field {
                    visible: root.draft.kind === "oauth-code"
                    Layout.fillWidth: true
                    label: "auth_url"
                    value: String(root.draft.auth_url || "")
                    placeholder: "https://provider.example/oauth/authorize"
                    onEdited: text => root.setDraftField("auth_url", text.trim())
                  }
                  Field {
                    Layout.fillWidth: true
                    label: "token_url"
                    value: String(root.draft.token_url || "")
                    placeholder: "https://provider.example/oauth/token"
                    onEdited: text => root.setDraftField("token_url", text.trim())
                  }
                  Field {
                    Layout.fillWidth: true
                    label: "scope"
                    value: String(root.draft.scope || "")
                    placeholder: "openid profile offline_access"
                    onEdited: text => root.setDraftField("scope", text.trim())
                  }
                }

                // Tool auth command field
                Field {
                  visible: root.draft.kind === "tool"
                  Layout.fillWidth: true
                  label: "command"
                  value: String(root.draft.command || "")
                  placeholder: "auth-helper --token"
                  onEdited: text => root.setDraftField("command", text)
                }

                // OAuth Device Authorization Live Flow Card
                Rectangle {
                  visible: root.draft.kind === "oauth-device" || root.draft.kind === "oauth-code"
                  Layout.fillWidth: true
                  implicitHeight: deviceCol.implicitHeight + Theme.space.inset * 2
                  radius: Theme.radius.card
                  color: Theme.surface
                  border.color: root.deviceAuthStatus === "authorized" ? Theme.success : (root.deviceAuthStatus === "awaiting" ? Theme.primary : Theme.rim)
                  border.width: 1

                  ColumnLayout {
                    id: deviceCol
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.inset }
                    spacing: Theme.space.gap

                    RowLayout {
                      Layout.fillWidth: true
                      spacing: Theme.space.gap
                      Icon { Layout.alignment: Qt.AlignVCenter; name: "key"; size: Theme.type.cardBody.size; color: Theme.primary }
                      Label {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.alignment: Qt.AlignVCenter
                        text: "OAUTH DEVICE LOGIN"
                        color: Theme.foreground
                        font.bold: true
                        font.pixelSize: Theme.type.meta.size
                        font.letterSpacing: Theme.type.meta.tracking
                        elide: Text.ElideRight
                      }
                      BadgePill {
                        Layout.alignment: Qt.AlignVCenter
                        text: root.deviceAuthStatus.toUpperCase()
                        tone: root.deviceAuthStatus === "authorized" ? Theme.success
                          : root.deviceAuthStatus === "failed" ? Theme.error
                          : root.deviceAuthStatus === "awaiting" || root.deviceAuthStatus === "starting" ? Theme.primary
                          : Theme.dim
                      }
                    }

                    TraceButton {
                      role: "primary"
                      dense: true
                      icon: "play"
                      text: "START DEVICE LOGIN"
                      busy: root.deviceAuthBusy
                      enabled: !root.deviceAuthBusy && root.draftName !== ""
                      tip: "POST /v1/projects/:id/auth/:provider/device"
                      onClicked: root.beginDeviceAuth(root.draftName)
                    }

                    Rectangle {
                      visible: root.deviceAuthSession !== null
                      Layout.fillWidth: true
                      implicitHeight: codeBox.implicitHeight + Theme.space.inset * 2
                      radius: Theme.radius.ctrl
                      color: Theme.canvas
                      border.color: Theme.rimStrong
                      border.width: 1

                      ColumnLayout {
                        id: codeBox
                        anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.inset }
                        spacing: Theme.space.tight

                        Caption { text: "USER CODE" }
                        RowLayout {
                          Layout.fillWidth: true
                          spacing: Theme.space.gap
                          Label {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.alignment: Qt.AlignVCenter
                            text: root.deviceAuthSession && root.deviceAuthSession.user_code ? String(root.deviceAuthSession.user_code) : "—"
                            color: Theme.primary
                            font.bold: true
                            font.pixelSize: Theme.type.input.size
                            font.letterSpacing: Theme.type.section.tracking
                            elide: Text.ElideRight
                          }
                          Chip {
                            visible: !!(root.deviceAuthSession && root.deviceAuthSession.user_code)
                            Layout.alignment: Qt.AlignVCenter
                            tonal: true
                            icon: "copy"
                            text: "COPY CODE"
                            onClicked: Omunculus.talk.copy(String(root.deviceAuthSession.user_code))
                          }
                        }

                        Caption { Layout.topMargin: Theme.space.tight; text: "VERIFICATION URI" }
                        RowLayout {
                          Layout.fillWidth: true
                          spacing: Theme.space.gap
                          Label {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.alignment: Qt.AlignVCenter
                            text: root.deviceAuthSession ? String(root.deviceAuthSession.verification_uri_complete || root.deviceAuthSession.verification_uri || "—") : "—"
                            color: Theme.secondary
                            font.pixelSize: Theme.type.log.size
                            elide: Text.ElideMiddle
                          }
                          Chip {
                            visible: !!(root.deviceAuthSession && (root.deviceAuthSession.verification_uri_complete || root.deviceAuthSession.verification_uri))
                            Layout.alignment: Qt.AlignVCenter
                            tonal: true
                            icon: "copy"
                            text: "COPY URL"
                            onClicked: Omunculus.talk.copy(String(root.deviceAuthSession.verification_uri_complete || root.deviceAuthSession.verification_uri))
                          }
                        }

                        Label {
                          visible: !!(root.deviceAuthSession && root.deviceAuthSession.expires_in)
                          Layout.fillWidth: true
                          text: "Expires in " + String(root.deviceAuthSession ? root.deviceAuthSession.expires_in : "") + "s" + (root.deviceAuthSession && root.deviceAuthSession.interval ? (" · polling every " + root.deviceAuthSession.interval + "s") : "")
                          color: Theme.dim
                          font.pixelSize: Theme.type.header.size
                        }
                      }
                    }

                    FieldError { Layout.fillWidth: true; text: root.deviceAuthError }
                  }
                }

                Flow {
                  Layout.fillWidth: true
                  spacing: Theme.space.gap
                  TraceButton {
                    role: "primary"
                    dense: true
                    icon: "check"
                    text: "SAVE PROVIDER"
                    sending: root.saving
                    enabled: root.draftName !== "" && !root.saving
                    onClicked: {
                      const raw = root.clone(root.draft)
                      const kind = String(raw.kind || "api_key")
                      const payload = { kind: kind }
                      if (typeof raw.url === "string" && raw.url.trim() !== "")
                        payload.url = raw.url.trim()
                      if (kind === "api_key") {
                        payload.key = typeof raw.key === "string" ? raw.key.trim() : ""
                      } else if (kind === "oauth-device") {
                        for (const k of ["client_id", "device_url", "token_url", "scope", "audience"])
                          if (typeof raw[k] === "string" && raw[k].trim() !== "") payload[k] = raw[k].trim()
                      } else if (kind === "oauth-code") {
                        for (const k of Object.keys(raw))
                          if (k !== "kind" && k !== "key" && k !== "url" && raw[k] !== null && raw[k] !== undefined && raw[k] !== "")
                            payload[k] = raw[k]
                      } else if (kind === "tool") {
                        for (const k of ["login", "refresh", "command"])
                          if (typeof raw[k] === "string" && raw[k].trim() !== "") payload[k] = raw[k].trim()
                      }
                      root.saveConfig("auth", root.draftName, payload, root.creatingNew ? null : root.originalName)
                    }
                  }
                  TraceButton {
                    visible: !root.creatingNew && root.originalName !== ""
                    role: "guarded"
                    dense: true
                    icon: "trash"
                    text: "DELETE"
                    enabled: !root.saving
                    onClicked: root.saveConfig("auth", root.originalName, null, null)
                  }
                }
              }

              // ============================================================
              // SECTION: SECRETS (OMAPASS VAULT, $ENV & SECRET BINDINGS)
              // ============================================================
              ColumnLayout {
                id: secretsSection
                visible: root.section === "secrets"
                Layout.fillWidth: true
                spacing: Theme.space.block

                Kicker {
                  Layout.fillWidth: true
                  text: root.creatingNew ? "NEW SECRET BINDING" : "SECRET REFERENCE BINDING"
                  tone: Theme.primary
                }

                SurfaceFrame {
                  Layout.fillWidth: true
                  implicitHeight: secretsVaultCol.implicitHeight + Theme.space.inset * 2

                  ColumnLayout {
                    id: secretsVaultCol
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.inset }
                    spacing: Theme.space.row

                    FactLine {
                      key: "omapass vault"
                      val: root.omapass === null ? "checking" : (root.omapass.installed ? ((root.omapass.accounts || []).length + " accounts") : "not installed")
                      tone: root.omapass && root.omapass.installed ? Theme.success : Theme.dim
                    }
                    FactLine {
                      key: "configured bindings"
                      val: String(Object.keys(root.doc.secrets || {}).length)
                    }
                    FactLine {
                      key: "resolved refs"
                      val: String(root.secretEntries.filter(e => e.bound === true).length)
                      tone: Theme.secondary
                    }
                  }
                }

                ColumnLayout {
                  visible: root.creatingNew || root.selectedKey !== ""
                  Layout.fillWidth: true
                  spacing: Theme.space.block

                  Field {
                    Layout.fillWidth: true
                    label: "secret name"
                    value: root.draftName
                    placeholder: "github_token"
                    onEdited: text => root.draftName = text.trim()
                  }

                  ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space.tight
                    Caption { text: "SECRET REFERENCE (OMAPASS:// OR $ENV)" }
                    SecretPicker {
                      Layout.fillWidth: true
                      uri: root.draft.uri || ""
                      entries: root.secretEntries
                      onSelected: chosen => root.setDraftField("uri", chosen)
                    }
                  }

                  Field {
                    Layout.fillWidth: true
                    label: "or type reference directly"
                    value: root.draft.uri || ""
                    placeholder: "omapass://github or $GITHUB_TOKEN"
                    onEdited: text => root.setDraftField("uri", text.trim())
                  }

                  Label {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: "omapass://<account> resolves natively outside the sandbox via omapass — secret values are never stored in config."
                    color: String(root.draft.uri || "").startsWith("omapass://") ? Theme.success : Theme.dim
                    font.pixelSize: Theme.type.log.size
                  }

                  Flow {
                    Layout.fillWidth: true
                    spacing: Theme.space.gap
                    TraceButton {
                      role: "primary"
                      dense: true
                      icon: "check"
                      text: "SAVE SECRET"
                      sending: root.saving
                      enabled: root.draftName !== "" && !root.saving
                      onClicked: root.saveConfig("secrets", root.draftName, { key: String(root.draft.uri || "").trim() }, root.creatingNew ? null : root.originalName)
                    }
                    TraceButton {
                      visible: !root.creatingNew && root.originalName !== ""
                      role: "guarded"
                      dense: true
                      icon: "trash"
                      text: "DELETE SECRET"
                      enabled: !root.saving
                      onClicked: root.saveConfig("secrets", root.originalName, null, null)
                    }
                  }
                }

                Label {
                  visible: !root.creatingNew && root.selectedKey === ""
                  Layout.fillWidth: true
                  wrapMode: Text.WordWrap
                  text: "Select a secret from the list or click NEW SECRET to bind an omapass:// entry or $ENV reference."
                  color: Theme.dim
                  font.pixelSize: Theme.type.body.size
                }
              }

              // ============================================================
              // SECTION: NODES
              // ============================================================
              ColumnLayout {
                id: nodesSection
                visible: root.section === "nodes"
                Layout.fillWidth: true
                spacing: Theme.space.block

                readonly property var activeNode: root.allNodes.find(n => n.id === root.selectedKey) || null
                readonly property string activeTestKey: root.creatingNew ? "__new__" : (activeNode ? activeNode.id : "")
                readonly property var testResult: activeTestKey !== "" ? (root.nodeTests[activeTestKey] || null) : null
                readonly property var hostedProjects: activeNode
                  ? (activeNode.isCurrent
                      ? (Omunculus.registry && Array.isArray(Omunculus.registry.localProjects) ? Omunculus.registry.localProjects : [])
                      : (Omunculus.registry && Omunculus.registry.remoteProjectsByNode ? (Omunculus.registry.remoteProjectsByNode[activeNode.id] || []) : []))
                  : []

                Kicker {
                  Layout.fillWidth: true
                  text: root.creatingNew ? "REGISTER NODE"
                    : (nodesSection.activeNode && nodesSection.activeNode.isCurrent ? "CURRENT NODE (CONNECTED)" : "NODE CONFIGURATION")
                  tone: Theme.primary
                }

                // Current connected node view
                SurfaceFrame {
                  visible: !root.creatingNew && nodesSection.activeNode !== null && nodesSection.activeNode.isCurrent
                  Layout.fillWidth: true
                  implicitHeight: currentNodeCol.implicitHeight + Theme.space.inset * 2

                  ColumnLayout {
                    id: currentNodeCol
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.inset }
                    spacing: Theme.space.gap

                    RowLayout {
                      Layout.fillWidth: true
                      spacing: Theme.space.gap
                      Icon { Layout.alignment: Qt.AlignVCenter; name: "server"; size: Theme.type.cardBody.size; color: Theme.primary }
                      Label {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.alignment: Qt.AlignVCenter
                        text: nodesSection.activeNode ? (nodesSection.activeNode.displayName || "local (this node)") : ""
                        color: Theme.foreground
                        font.bold: true
                        font.pixelSize: Theme.type.cardBody.size
                        elide: Text.ElideRight
                      }
                      BadgePill {
                        Layout.alignment: Qt.AlignVCenter
                        text: "CURRENT"
                        tone: Omunculus.connected ? Theme.success : Theme.warning
                      }
                      BadgePill {
                        Layout.alignment: Qt.AlignVCenter
                        text: "SAME HOST"
                        tone: Theme.secondary
                      }
                      BadgePill {
                        Layout.alignment: Qt.AlignVCenter
                        text: nodesSection.activeNode ? String(nodesSection.activeNode.kind || "socket").toUpperCase() : "SOCKET"
                        tone: Theme.dim
                      }
                    }

                    FactLine {
                      key: "status"
                      val: Omunculus.connected ? "connected" : "offline"
                      tone: Omunculus.connected ? Theme.success : Theme.warning
                    }
                    FactLine {
                      key: "target"
                      val: nodesSection.activeNode
                        ? (nodesSection.activeNode.kind === "http" ? String(nodesSection.activeNode.url || "") : String(nodesSection.activeNode.socket || ""))
                        : ""
                    }
                    FactLine {
                      key: "local projects"
                      val: String(nodesSection.hostedProjects.length)
                    }

                    Flow {
                      Layout.fillWidth: true
                      spacing: Theme.space.gap
                      TraceButton {
                        role: "primary"
                        dense: true
                        icon: "play"
                        text: "TEST CONNECTION"
                        busy: !!(nodesSection.testResult && nodesSection.testResult.state === "testing")
                        onClicked: root.testNodeConnection(nodesSection.activeNode)
                      }
                      TraceButton {
                        role: "action"
                        dense: true
                        text: "REFRESH NODES"
                        onClicked: { if (Omunculus.registry) Omunculus.registry.loadNodes() }
                      }
                      TraceButton {
                        role: "action"
                        dense: true
                        icon: "plus"
                        text: "ADD NODE"
                        enabled: root.activeServerEndpoint() !== ""
                        onClicked: root.startNewItem()
                      }
                    }

                    Label {
                      visible: nodesSection.testResult !== null
                      Layout.fillWidth: true
                      text: nodesSection.testResult ? nodesSection.testResult.message : ""
                      color: nodesSection.testResult && nodesSection.testResult.state === "ok" ? Theme.success
                        : nodesSection.testResult && nodesSection.testResult.state === "error" ? Theme.error
                        : Theme.dim
                      font.pixelSize: Theme.type.log.size
                      wrapMode: Text.WordWrap
                    }

                    Kicker {
                      visible: nodesSection.hostedProjects.length > 0
                      Layout.fillWidth: true
                      text: "HOSTED PROJECTS"
                    }
                    Repeater {
                      model: nodesSection.hostedProjects
                      delegate: RowLayout {
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: Theme.space.gap
                        Label {
                          Layout.fillWidth: true
                          Layout.minimumWidth: 0
                          Layout.alignment: Qt.AlignVCenter
                          text: modelData.id || ""
                          color: Theme.foreground
                          font.pixelSize: Theme.type.body.size
                          elide: Text.ElideRight
                        }
                        Chip {
                          Layout.alignment: Qt.AlignVCenter
                          tonal: true
                          text: "OPEN"
                          onClicked: Omunculus.pick(modelData.id)
                        }
                      }
                    }
                  }
                }

                // Register new node / edit peer or extra same-host node
                ColumnLayout {
                  visible: root.creatingNew || (nodesSection.activeNode !== null && !nodesSection.activeNode.isCurrent)
                  Layout.fillWidth: true
                  spacing: Theme.space.block

                  RowLayout {
                    visible: !root.creatingNew && nodesSection.activeNode !== null
                    Layout.fillWidth: true
                    spacing: Theme.space.tight
                    BadgePill {
                      text: root.isSameHostNode({ kind: root.draft.kind || "socket", url: root.draft.url || "" }) ? "SAME HOST" : "REMOTE"
                      tone: root.isSameHostNode({ kind: root.draft.kind || "socket", url: root.draft.url || "" }) ? Theme.secondary : Theme.primary
                    }
                    BadgePill {
                      text: nodesSection.activeNode && nodesSection.activeNode.auth_configured ? "AUTH READY" : "NO AUTH"
                      tone: nodesSection.activeNode && nodesSection.activeNode.auth_configured ? Theme.success : Theme.dim
                    }
                    Item { Layout.fillWidth: true }
                    TraceButton {
                      role: "action"
                      dense: true
                      text: "REFRESH NODES"
                      onClicked: { if (Omunculus.registry) Omunculus.registry.loadNodes() }
                    }
                  }

                  Field {
                    visible: root.creatingNew
                    Layout.fillWidth: true
                    label: "node id"
                    value: root.draftName
                    placeholder: "local-worker or gpu-node"
                    onEdited: text => root.draftName = text.trim()
                  }

                  FactLine {
                    visible: !root.creatingNew
                    key: "node id"
                    val: root.draftName
                  }

                  ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space.tight
                    Caption { text: "TRANSPORT" }
                    Flow {
                      Layout.fillWidth: true
                      spacing: Theme.space.tight
                      Chip {
                        text: "LOCAL SOCKET"
                        checked: (root.draft.kind || "socket") !== "http"
                        onClicked: root.setDraftField("kind", "socket")
                      }
                      Chip {
                        text: "HTTP / HTTPS"
                        checked: root.draft.kind === "http"
                        onClicked: root.setDraftField("kind", "http")
                      }
                    }
                  }

                  Field {
                    visible: (root.draft.kind || "socket") !== "http"
                    Layout.fillWidth: true
                    label: "unix socket path"
                    value: String(root.draft.socket || "")
                    placeholder: "/run/omunculus/worker.sock"
                    onEdited: text => root.setDraftField("socket", text.trim())
                  }

                  Field {
                    visible: root.draft.kind === "http"
                    Layout.fillWidth: true
                    label: "endpoint url"
                    value: String(root.draft.url || "")
                    placeholder: "http://127.0.0.1:4001 or https://gpu.example.com"
                    onEdited: text => root.setDraftField("url", text.trim())
                  }

                  Label {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: (root.draft.kind || "socket") !== "http"
                      ? "Unix socket — automatically recognized as another node on this machine."
                      : (root.isLoopbackUrl(root.draft.url)
                          ? "Loopback URL — automatically recognized as another node on this machine."
                          : "Remote HTTP(S) node endpoint.")
                    color: root.isSameHostNode({ kind: root.draft.kind || "socket", url: root.draft.url || "" }) ? Theme.success : Theme.dim
                    font.pixelSize: Theme.type.log.size
                  }

                  GridLayout {
                    visible: root.draft.kind === "http"
                    Layout.fillWidth: true
                    columns: editorCol.width < 420 ? 1 : 2
                    columnSpacing: Theme.space.gap
                    rowSpacing: Theme.space.gap

                    Field {
                      Layout.fillWidth: true
                      Layout.alignment: Qt.AlignTop
                      label: "bearer token env var (optional)"
                      value: String(root.draft.token_env || "")
                      placeholder: "OMUNCULUS_PEER_TOKEN"
                      onEdited: text => root.setDraftField("token_env", text.trim())
                    }
                    Field {
                      Layout.fillWidth: true
                      Layout.alignment: Qt.AlignTop
                      label: "bearer token literal (optional)"
                      value: String(root.draft.token || "")
                      placeholder: nodesSection.activeNode && nodesSection.activeNode.auth_configured ? "(unchanged)" : "token..."
                      onEdited: text => root.setDraftField("token", text.trim())
                    }
                  }

                  Flow {
                    Layout.fillWidth: true
                    spacing: Theme.space.gap
                    TraceButton {
                      role: "primary"
                      dense: true
                      icon: "check"
                      text: "SAVE NODE"
                      sending: root.saving
                      enabled: root.draftName !== "" && !root.saving
                      onClicked: root.saveNode()
                    }
                    TraceButton {
                      role: "action"
                      dense: true
                      icon: "play"
                      text: "TEST CONNECTION"
                      busy: !!(nodesSection.testResult && nodesSection.testResult.state === "testing")
                      onClicked: root.testNodeConnection({
                        kind: root.draft.kind || "socket",
                        socket: root.draft.socket || "",
                        url: root.draft.url || ""
                      }, nodesSection.activeTestKey)
                    }
                    TraceButton {
                      visible: !root.creatingNew && nodesSection.activeNode !== null && !nodesSection.activeNode.isCurrent
                      role: "guarded"
                      dense: true
                      icon: "trash"
                      text: "DELETE NODE"
                      enabled: !root.saving
                      onClicked: root.deleteNode(nodesSection.activeNode.id)
                    }
                  }

                  Label {
                    visible: nodesSection.testResult !== null
                    Layout.fillWidth: true
                    text: nodesSection.testResult ? nodesSection.testResult.message : ""
                    color: nodesSection.testResult && nodesSection.testResult.state === "ok" ? Theme.success
                      : nodesSection.testResult && nodesSection.testResult.state === "error" ? Theme.error
                      : Theme.dim
                    font.pixelSize: Theme.type.log.size
                    wrapMode: Text.WordWrap
                  }

                  SurfaceFrame {
                    visible: !root.creatingNew && nodesSection.hostedProjects.length > 0
                    Layout.fillWidth: true
                    implicitHeight: peerProjectsCol.implicitHeight + Theme.space.inset * 2

                    ColumnLayout {
                      id: peerProjectsCol
                      anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.inset }
                      spacing: Theme.space.gap

                      Kicker { Layout.fillWidth: true; text: "HOSTED PROJECTS" }
                      Repeater {
                        model: nodesSection.hostedProjects
                        delegate: RowLayout {
                          required property var modelData
                          Layout.fillWidth: true
                          spacing: Theme.space.gap
                          Label {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.alignment: Qt.AlignVCenter
                            text: modelData.id || ""
                            color: Theme.foreground
                            font.pixelSize: Theme.type.body.size
                            elide: Text.ElideRight
                          }
                          Chip {
                            Layout.alignment: Qt.AlignVCenter
                            tonal: true
                            text: "OPEN"
                            onClicked: Omunculus.pick(modelData.id)
                          }
                        }
                      }
                    }
                  }
                }
              }

              // ============================================================
              // SECTION 5: PROJECTS
              // ============================================================
              ColumnLayout {
                id: projectsSection
                visible: root.section === "projects"
                Layout.fillWidth: true
                spacing: Theme.space.block

                readonly property var activeProj: (Omunculus.registry && Array.isArray(Omunculus.registry.boardProjects) ? Omunculus.registry.boardProjects : []).find(p => p.id === root.selectedKey) || null
                readonly property bool isCurrent: activeProj !== null && activeProj.id === Omunculus.project

                Kicker { Layout.fillWidth: true; text: "PROJECT BASE SETTINGS"; tone: Theme.primary }

                Rectangle {
                  visible: projectsSection.activeProj !== null
                  Layout.fillWidth: true
                  implicitHeight: projCardCol.implicitHeight + Theme.space.inset * 2
                  radius: Theme.radius.card
                  color: Theme.surface
                  border.color: Theme.rim
                  border.width: 1

                  ColumnLayout {
                    id: projCardCol
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.inset }
                    spacing: Theme.space.gap

                    RowLayout {
                      Layout.fillWidth: true
                      spacing: Theme.space.gap
                      Label {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.alignment: Qt.AlignVCenter
                        text: projectsSection.activeProj ? projectsSection.activeProj.id : ""
                        color: Theme.foreground
                        font.bold: true
                        font.pixelSize: Theme.type.cardBody.size
                        elide: Text.ElideRight
                      }
                      Chip {
                        visible: !projectsSection.isCurrent && projectsSection.activeProj !== null
                        Layout.alignment: Qt.AlignVCenter
                        tonal: true
                        text: "SWITCH TO PROJECT"
                        onClicked: Omunculus.pick(projectsSection.activeProj.id)
                      }
                      BadgePill {
                        visible: projectsSection.isCurrent
                        Layout.alignment: Qt.AlignVCenter
                        text: "ACTIVE"
                        tone: Theme.primary
                      }
                    }

                    FactLine {
                      key: "endpoint"
                      val: projectsSection.activeProj ? String(projectsSection.activeProj.socket || "") : ""
                    }
                    FactLine {
                      key: "root"
                      val: projectsSection.isCurrent && root.fullSetup ? String(root.fullSetup.root || "") : ""
                    }
                  }
                }

                // Editable base settings + budget cap for the active project
                ColumnLayout {
                  visible: projectsSection.isCurrent
                  Layout.fillWidth: true
                  spacing: Theme.space.block

                  Kicker { Layout.fillWidth: true; text: "DEFAULTS & BUDGET CAP"; tone: Theme.secondary }

                  Flow {
                    Layout.fillWidth: true
                    spacing: Theme.space.block
                    LabeledControl {
                      label: "default agent"
                      Dropdown {
                        Layout.alignment: Qt.AlignVCenter
                        options: [""].concat(root.allAgentNames)
                        current: String(root.policyDraft.default_agent || "")
                        describe: v => v === "" ? "auto" : v
                        onPicked: v => root.setPolicyField("default_agent", v)
                      }
                    }
                    LabeledControl {
                      label: "default workspace"
                      Dropdown {
                        Layout.alignment: Qt.AlignVCenter
                        options: [""].concat(root.allWorkspaceNames)
                        current: String(root.policyDraft.workspace || "")
                        describe: v => v === "" ? "project root" : v
                        onPicked: v => root.setPolicyField("workspace", v)
                      }
                    }
                    LabeledControl {
                      label: "default workflow"
                      Dropdown {
                        Layout.alignment: Qt.AlignVCenter
                        options: [""].concat(root.allWorkflowNames)
                        current: String(root.policyDraft.workflow || "")
                        describe: v => v === "" ? "none" : v
                        onPicked: v => root.setPolicyField("workflow", v)
                      }
                    }
                  }

                  GridLayout {
                    Layout.fillWidth: true
                    columns: editorCol.width < 420 ? 1 : 2
                    columnSpacing: Theme.space.gap
                    rowSpacing: Theme.space.gap
                    Field {
                      Layout.fillWidth: true
                      Layout.alignment: Qt.AlignTop
                      label: "budget cap (US$)"
                      value: root.policyDraft.budget && root.policyDraft.budget.limit_usd !== undefined ? String(root.policyDraft.budget.limit_usd) : ""
                      placeholder: "25.00"
                      onEdited: text => root.setBudgetField("limit_usd", text.trim())
                    }
                    Field {
                      Layout.fillWidth: true
                      Layout.alignment: Qt.AlignTop
                      label: "warn threshold (%)"
                      value: root.policyDraft.budget && root.policyDraft.budget.warn_pct !== undefined ? String(root.policyDraft.budget.warn_pct) : ""
                      placeholder: "80"
                      onEdited: text => root.setBudgetField("warn_pct", text.trim())
                    }
                  }

                  TraceButton {
                    role: "primary"
                    dense: true
                    icon: "check"
                    text: "SAVE PROJECT DEFAULTS"
                    sending: root.saving
                    enabled: !root.saving
                    onClicked: root.savePolicySection()
                  }
                }
              }

              // ============================================================
              // SECTION 6: MODELS (WITH FALLBACK CHAIN, PRICING & PROBE!)
              // ============================================================
              ColumnLayout {
                visible: root.section === "models"
                Layout.fillWidth: true
                spacing: Theme.space.block

                Kicker { Layout.fillWidth: true; text: root.creatingNew ? "NEW MODEL" : "MODEL CONFIGURATION"; tone: Theme.primary }

                Field {
                  Layout.fillWidth: true
                  label: "model alias"
                  value: root.draftName
                  placeholder: "sonnet"
                  onEdited: text => root.draftName = text.trim()
                }

                ColumnLayout {
                  Layout.fillWidth: true
                  spacing: Theme.space.tight
                  Caption { text: "API ADAPTER" }
                  Flow {
                    Layout.fillWidth: true
                    spacing: Theme.space.tight
                    Repeater {
                      model: ["openai-completions", "openai-responses", "anthropic-messages", "command", "module"]
                      delegate: Chip {
                        required property string modelData
                        text: modelData
                        checked: (root.draft.api || "") === modelData
                        onClicked: {
                          root.setDraftField("api", modelData)
                          if (modelData === "anthropic-messages" && !(root.draft.body && root.draft.body.max_tokens))
                            root.setModelMaxTokens("16384")
                        }
                      }
                    }
                  }
                }

                GridLayout {
                  Layout.fillWidth: true
                  columns: editorCol.width < 420 ? 1 : 2
                  columnSpacing: Theme.space.gap
                  rowSpacing: Theme.space.gap
                  LabeledControl {
                    Layout.fillWidth: true
                    label: "provider"
                    Dropdown {
                      Layout.fillWidth: true
                      Layout.alignment: Qt.AlignVCenter
                      options: [""].concat(root.allProviderNames)
                      current: String(root.draft.provider || "")
                      describe: v => v === "" ? "none" : v
                      onPicked: v => root.applyModelProvider(v)
                    }
                  }
                  Field {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    label: "provider model id"
                    value: String(root.draft.model || "")
                    placeholder: "claude-sonnet-4-5"
                    onEdited: text => root.setDraftField("model", text.trim())
                  }
                }

                ColumnLayout {
                  id: discoveredModelsBox
                  readonly property string cacheKey: root.discoveredCacheKey(root.draft.provider, root.draft.url)
                  readonly property var state: root.discoveredModelsByProvider[cacheKey] || null
                  readonly property var allItems: state && Array.isArray(state.items) ? state.items : []
                  readonly property var filteredItems: {
                    const q = root.modelDiscoveryFilter.trim().toLowerCase()
                    const matched = q === ""
                      ? allItems
                      : allItems.filter(m => String(m.id || "").toLowerCase().indexOf(q) >= 0 || String(m.label || "").toLowerCase().indexOf(q) >= 0)
                    return matched.slice(0, 16)
                  }
                  visible: String(root.draft.provider || "").trim() !== "" || String(root.draft.url || "").trim() !== ""
                  Layout.fillWidth: true
                  spacing: Theme.space.tight

                  RowLayout {
                    Layout.fillWidth: true
                    spacing: Theme.space.tight
                    Caption {
                      Layout.alignment: Qt.AlignVCenter
                      text: "AVAILABLE MODELS"
                    }
                    BadgePill {
                      visible: discoveredModelsBox.allItems.length > 0
                      Layout.alignment: Qt.AlignVCenter
                      text: String(discoveredModelsBox.allItems.length)
                      tone: Theme.secondary
                    }
                    Item { Layout.fillWidth: true }
                    Chip {
                      Layout.alignment: Qt.AlignVCenter
                      tonal: true
                      text: discoveredModelsBox.state && discoveredModelsBox.state.loading ? "FETCHING..."
                        : (discoveredModelsBox.allItems.length > 0 ? "REFRESH" : "FETCH MODELS")
                      enabled: !(discoveredModelsBox.state && discoveredModelsBox.state.loading) && !!Omunculus.socket
                      onClicked: root.fetchProviderModels(root.draft.provider || "", true)
                    }
                  }

                  FilterBox {
                    visible: discoveredModelsBox.allItems.length > 8
                    Layout.fillWidth: true
                    dense: true
                    placeholderText: "Filter discovered models..."
                    onApplied: value => root.modelDiscoveryFilter = value
                  }

                  Label {
                    visible: !!(discoveredModelsBox.state && discoveredModelsBox.state.loading)
                    Layout.fillWidth: true
                    text: "Querying provider /models..."
                    color: Theme.dim
                    font.pixelSize: Theme.type.log.size
                  }

                  Label {
                    visible: !!(discoveredModelsBox.state && !discoveredModelsBox.state.loading && discoveredModelsBox.state.error !== "")
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: (discoveredModelsBox.state ? discoveredModelsBox.state.error : "") + " — you can still type any model ID above."
                    color: Theme.warning
                    font.pixelSize: Theme.type.log.size
                  }

                  Flow {
                    visible: discoveredModelsBox.filteredItems.length > 0
                    Layout.fillWidth: true
                    spacing: Theme.space.tight
                    Repeater {
                      model: discoveredModelsBox.filteredItems
                      delegate: Chip {
                        required property var modelData
                        text: String(modelData.id || "")
                        checked: String(root.draft.model || "") === String(modelData.id || "")
                        onClicked: root.applyDiscoveredModel(modelData.id)
                      }
                    }
                  }

                  Label {
                    visible: discoveredModelsBox.allItems.length > discoveredModelsBox.filteredItems.length
                    Layout.fillWidth: true
                    text: "Showing " + discoveredModelsBox.filteredItems.length + " of " + discoveredModelsBox.allItems.length + " models — filter above to narrow."
                    color: Theme.faint
                    font.pixelSize: Theme.type.log.size
                  }
                }

                RowLayout {
                  id: modelEndpointRow
                  Layout.fillWidth: true
                  spacing: Theme.space.gap
                  readonly property string providerUrl: {
                    const provName = String(root.draft.provider || "")
                    const prov = provName !== "" && doc.auth ? doc.auth[provName] : null
                    return prov && typeof prov.url === "string" ? prov.url.trim() : ""
                  }
                  Field {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    label: modelEndpointRow.providerUrl !== "" ? "endpoint url override (optional)" : "endpoint url"
                    value: String(root.draft.url || "")
                    placeholder: modelEndpointRow.providerUrl !== "" ? ("inherits " + modelEndpointRow.providerUrl) : "https://api.openai.com/v1/chat/completions"
                    onEdited: text => root.setDraftField("url", text.trim() === "" ? null : text.trim())
                  }
                  LabeledControl {
                    label: "streaming"
                    Chip {
                      Layout.alignment: Qt.AlignVCenter
                      text: "STREAM"
                      checked: !!root.draft.stream
                      onClicked: root.setDraftField("stream", root.draft.stream ? null : true)
                    }
                  }
                }

                Field {
                  visible: root.draft.api === "anthropic-messages"
                  Layout.fillWidth: true
                  label: "max_tokens (anthropic-messages required)"
                  value: root.draft.body && root.draft.body.max_tokens !== undefined ? String(root.draft.body.max_tokens) : ""
                  placeholder: "16384"
                  onEdited: text => root.setModelMaxTokens(text)
                }

                // Fallback Chain
                Kicker { Layout.fillWidth: true; text: "FALLBACK CHAIN"; tone: Theme.secondary }
                Flow {
                  Layout.fillWidth: true
                  spacing: Theme.space.tight
                  Repeater {
                    model: Array.isArray(root.draft.fallback) ? root.draft.fallback : []
                    delegate: Chip {
                      required property string modelData
                      required property int index
                      text: (index + 1) + " · " + modelData + " ×"
                      checked: true
                      tip: "remove from fallback chain"
                      onClicked: root.removeModelFallback(modelData)
                    }
                  }
                  Dropdown {
                    options: root.allModelNames.filter(m => m !== root.draftName && !(Array.isArray(root.draft.fallback) && root.draft.fallback.includes(m)))
                    current: ""
                    label: "+ ADD FALLBACK"
                    onPicked: opt => root.addModelFallback(opt)
                  }
                }

                // Pricing (US$ per 1M tokens)
                Kicker { Layout.fillWidth: true; text: "PRICING (US$ / 1M TOKENS)"; tone: Theme.secondary }
                GridLayout {
                  Layout.fillWidth: true
                  columns: editorCol.width < 520 ? 2 : 4
                  columnSpacing: Theme.space.gap
                  rowSpacing: Theme.space.gap
                  Field {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    label: "input"
                    value: root.draft.price && root.draft.price.input !== undefined ? String(root.draft.price.input) : ""
                    placeholder: "3.0"
                    onEdited: text => root.setModelPrice("input", text)
                  }
                  Field {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    label: "output"
                    value: root.draft.price && root.draft.price.output !== undefined ? String(root.draft.price.output) : ""
                    placeholder: "15.0"
                    onEdited: text => root.setModelPrice("output", text)
                  }
                  Field {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    label: "cache write"
                    value: root.draft.price && root.draft.price.cache_write !== undefined ? String(root.draft.price.cache_write) : ""
                    placeholder: "3.75"
                    onEdited: text => root.setModelPrice("cache_write", text)
                  }
                  Field {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    label: "cache read"
                    value: root.draft.price && root.draft.price.cache_read !== undefined ? String(root.draft.price.cache_read) : ""
                    placeholder: "0.30"
                    onEdited: text => root.setModelPrice("cache_read", text)
                  }
                }

                Flow {
                  Layout.fillWidth: true
                  spacing: Theme.space.gap
                  TraceButton {
                    role: "action"
                    dense: true
                    icon: "play"
                    text: "PROBE MODEL"
                    busy: root.probingModel
                    enabled: !root.probingModel && root.draftName !== "" && root.draft.api !== "command"
                    tip: "run model_test against this model configuration"
                    onClicked: root.probeCurrentModel()
                  }
                  TraceButton {
                    role: "primary"
                    dense: true
                    icon: "check"
                    text: "SAVE MODEL"
                    sending: root.saving
                    enabled: root.draftName !== "" && !root.saving
                    onClicked: root.saveConfig("models", root.draftName, root.draft, root.creatingNew ? null : root.originalName)
                  }
                  TraceButton {
                    visible: !root.creatingNew && root.originalName !== ""
                    role: "guarded"
                    dense: true
                    icon: "trash"
                    text: "DELETE"
                    enabled: !root.saving
                    onClicked: root.saveConfig("models", root.originalName, null, null)
                  }
                }

                Label {
                  visible: root.probeOutput !== ""
                  Layout.fillWidth: true
                  text: root.probeOutput
                  color: root.probeFailed ? Theme.error : Theme.success
                  font.pixelSize: Theme.type.log.size
                  wrapMode: Text.WordWrap
                }
              }

              // ============================================================
              // SECTION 7: AGENTS (PORTRAITS, DEPTH, MODEL, PROMPT EDITOR!)
              // ============================================================
              ColumnLayout {
                visible: root.section === "agents"
                Layout.fillWidth: true
                spacing: Theme.space.block

                Kicker { Layout.fillWidth: true; text: root.creatingNew ? "NEW AGENT PROFILE" : "AGENT PROFILE"; tone: Theme.primary }

                RowLayout {
                  Layout.fillWidth: true
                  spacing: Theme.space.inset

                  Portrait {
                    Layout.alignment: Qt.AlignBottom
                    Layout.preferredWidth: Theme.size.control
                    Layout.preferredHeight: Theme.size.control
                    agent: root.draftName || "?"
                    source: root.draftName ? agentImages.source(root.draftName) : ""
                    tone: Omunculus.talk.toneOf(root.draftName)
                    framed: true
                  }

                  Field {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignBottom
                    label: "agent name"
                    value: root.draftName
                    placeholder: "architect"
                    onEdited: text => root.draftName = text.trim()
                  }
                }

                Flow {
                  Layout.fillWidth: true
                  spacing: Theme.space.block

                  NumberField {
                    width: Theme.size.cardMin + Theme.space.page
                    label: "depth"
                    number: root.draft.depth !== undefined ? Number(root.draft.depth) : 0
                    minimum: 0
                    onNumberEdited: n => root.setDraftField("depth", n)
                  }

                  LabeledControl {
                    label: "default model"
                    Dropdown {
                      Layout.alignment: Qt.AlignVCenter
                      options: [""].concat(root.allModelNames)
                      current: String(root.draft.model || "")
                      describe: v => v === "" ? "inherit" : v
                      onPicked: m => root.setDraftField("model", m)
                    }
                  }

                  LabeledControl {
                    label: "execution"
                    Chip {
                      Layout.alignment: Qt.AlignVCenter
                      text: "WORKFLOW ONLY"
                      checked: !!root.draft.workflow_only
                      tip: "runs only as a stage of a workflow"
                      onClicked: root.setDraftField("workflow_only", root.draft.workflow_only ? null : true)
                    }
                  }
                }

                TextArea {
                  id: agentPromptArea
                  Layout.fillWidth: true
                  label: "system prompt"
                  placeholderText: "Instructions and role definition for this agent..."
                  maxLines: 12
                  onTextChanged: {
                    if (root.section === "agents" && String(root.draft.text || "") !== text)
                      root.setDraftField("text", text)
                  }
                }

                Field {
                  Layout.fillWidth: true
                  label: "granted tools & skills (comma-separated)"
                  value: Array.isArray(root.draft.granted) ? root.draft.granted.join(", ") : (Array.isArray(root.draft.tools) ? root.draft.tools.join(", ") : "")
                  placeholder: "read, edit, skills"
                  onEdited: text => {
                    const key = root.draft.granted !== undefined ? "granted" : "tools"
                    const items = root.parseCsv(text)
                    root.setDraftField(key, items.length > 0 ? items : null)
                  }
                }

                Flow {
                  Layout.fillWidth: true
                  spacing: Theme.space.gap
                  TraceButton {
                    role: "primary"
                    dense: true
                    icon: "check"
                    text: "SAVE AGENT"
                    sending: root.saving
                    enabled: root.draftName !== "" && !root.saving
                    onClicked: root.saveConfig("agents", root.draftName, root.draft, root.creatingNew ? null : root.originalName)
                  }
                  TraceButton {
                    visible: !root.creatingNew && root.originalName !== "" && !!(root.doc.agents || {})[root.originalName]
                    role: "guarded"
                    dense: true
                    icon: "trash"
                    text: "DELETE"
                    enabled: !root.saving
                    onClicked: root.saveConfig("agents", root.originalName, null, null)
                  }
                }
              }

              // ============================================================
              // SECTION: POLICY ([policy], [policy.budget], [worktree], [store])
              // ============================================================
              ColumnLayout {
                id: policySection
                visible: root.section === "policy"
                Layout.fillWidth: true
                spacing: Theme.space.block

                readonly property string activeSubsection: root.selectedKey || "core"

                // a. Core [policy]
                ColumnLayout {
                  visible: policySection.activeSubsection === "core"
                  Layout.fillWidth: true
                  spacing: Theme.space.block

                  Kicker { Layout.fillWidth: true; text: "[POLICY] EXECUTION & RETRIES"; tone: Theme.primary }
                  GridLayout {
                    Layout.fillWidth: true
                    columns: editorCol.width < 420 ? 1 : 2
                    columnSpacing: Theme.space.gap
                    rowSpacing: Theme.space.gap

                    Field {
                      Layout.fillWidth: true
                      Layout.alignment: Qt.AlignTop
                      label: "max_retries"
                      value: root.policyDraft.max_retries !== undefined ? String(root.policyDraft.max_retries) : ""
                      placeholder: "2"
                      onEdited: text => root.setPolicyField("max_retries", text.trim())
                    }
                    Field {
                      Layout.fillWidth: true
                      Layout.alignment: Qt.AlignTop
                      label: "max_reopens"
                      value: root.policyDraft.max_reopens !== undefined ? String(root.policyDraft.max_reopens) : ""
                      placeholder: "no limit"
                      onEdited: text => root.setPolicyField("max_reopens", text.trim())
                    }
                    Field {
                      Layout.fillWidth: true
                      Layout.alignment: Qt.AlignTop
                      label: "assemble tool"
                      value: String(root.policyDraft.assemble || "")
                      placeholder: "default prompt assembler"
                      onEdited: text => root.setPolicyField("assemble", text.trim())
                    }
                    Field {
                      Layout.fillWidth: true
                      Layout.alignment: Qt.AlignTop
                      label: "memory_bytes"
                      value: root.policyDraft.memory_bytes !== undefined ? String(root.policyDraft.memory_bytes) : ""
                      placeholder: "32768"
                      onEdited: text => root.setPolicyField("memory_bytes", text.trim())
                    }
                  }

                  TraceButton {
                    role: "primary"
                    dense: true
                    icon: "check"
                    text: "SAVE POLICY"
                    sending: root.saving
                    enabled: !root.saving
                    tip: "PUT /v1/projects/:id/config/policy"
                    onClicked: root.savePolicySection()
                  }
                }

                // b. [policy.budget]
                ColumnLayout {
                  visible: policySection.activeSubsection === "budget"
                  Layout.fillWidth: true
                  spacing: Theme.space.block

                  Kicker { Layout.fillWidth: true; text: "[POLICY.BUDGET] SPEND GUARDRAILS"; tone: Theme.secondary }
                  GridLayout {
                    Layout.fillWidth: true
                    columns: editorCol.width < 420 ? 1 : 2
                    columnSpacing: Theme.space.gap
                    rowSpacing: Theme.space.gap

                    Field {
                      Layout.fillWidth: true
                      Layout.alignment: Qt.AlignTop
                      label: "limit_usd (cap)"
                      value: root.policyDraft.budget && root.policyDraft.budget.limit_usd !== undefined ? String(root.policyDraft.budget.limit_usd) : ""
                      placeholder: "50.00"
                      onEdited: text => root.setBudgetField("limit_usd", text.trim())
                    }
                    Field {
                      Layout.fillWidth: true
                      Layout.alignment: Qt.AlignTop
                      label: "warn_pct (1-100)"
                      value: root.policyDraft.budget && root.policyDraft.budget.warn_pct !== undefined ? String(root.policyDraft.budget.warn_pct) : ""
                      placeholder: "80"
                      onEdited: text => root.setBudgetField("warn_pct", text.trim())
                    }
                  }

                  Flow {
                    Layout.fillWidth: true
                    spacing: Theme.space.block
                    LabeledControl {
                      label: "on exceed"
                      Chip {
                        Layout.alignment: Qt.AlignVCenter
                        text: "BLOCK"
                        checked: !root.policyDraft.budget || (root.policyDraft.budget.on_exceed || "block") === "block"
                        onClicked: root.setBudgetField("on_exceed", "block")
                      }
                      Chip {
                        Layout.alignment: Qt.AlignVCenter
                        text: "FALLBACK LOCAL"
                        checked: !!(root.policyDraft.budget && root.policyDraft.budget.on_exceed === "fallback_local")
                        onClicked: root.setBudgetField("on_exceed", "fallback_local")
                      }
                    }
                    LabeledControl {
                      visible: !!(root.policyDraft.budget && root.policyDraft.budget.on_exceed === "fallback_local")
                      label: "fallback model"
                      Dropdown {
                        Layout.alignment: Qt.AlignVCenter
                        options: [""].concat(root.allModelNames)
                        current: String((root.policyDraft.budget && root.policyDraft.budget.fallback_model) || "")
                        describe: v => v === "" ? "choose model" : v
                        onPicked: m => root.setBudgetField("fallback_model", m)
                      }
                    }
                  }

                  TraceButton {
                    role: "primary"
                    dense: true
                    icon: "check"
                    text: "SAVE POLICY"
                    sending: root.saving
                    enabled: !root.saving
                    tip: "PUT /v1/projects/:id/config/policy"
                    onClicked: root.savePolicySection()
                  }
                }

                // c. [worktree] (read-only mirror from project config)
                ColumnLayout {
                  visible: policySection.activeSubsection === "worktree"
                  Layout.fillWidth: true
                  spacing: Theme.space.block

                  Kicker { Layout.fillWidth: true; text: "[WORKTREE] ISOLATION"; tone: Theme.secondary }

                  SurfaceFrame {
                    Layout.fillWidth: true
                    implicitHeight: worktreeCol.implicitHeight + Theme.space.inset * 2

                    ColumnLayout {
                      id: worktreeCol
                      anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.inset }
                      spacing: Theme.space.row

                      FactLine {
                        key: "prefix"
                        val: root.worktreeDraft.prefix ? String(root.worktreeDraft.prefix) : "not set"
                        tone: root.worktreeDraft.prefix ? Theme.foreground : Theme.dim
                      }
                      FactLine {
                        key: "setup_hook"
                        val: root.worktreeDraft.setup_hook ? String(root.worktreeDraft.setup_hook) : "not set"
                        tone: root.worktreeDraft.setup_hook ? Theme.foreground : Theme.dim
                      }
                      FactLine {
                        key: "port_start"
                        val: root.worktreeDraft.port_start !== undefined ? String(root.worktreeDraft.port_start) : "not set"
                        tone: root.worktreeDraft.port_start !== undefined ? Theme.foreground : Theme.dim
                      }
                      FactLine {
                        key: "port_end"
                        val: root.worktreeDraft.port_end !== undefined ? String(root.worktreeDraft.port_end) : "not set"
                        tone: root.worktreeDraft.port_end !== undefined ? Theme.foreground : Theme.dim
                      }
                    }
                  }

                  Label {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: "Configured on the server under [worktree]. Host paths and setup hooks are read-only over the config API."
                    color: Theme.dim
                    font.pixelSize: Theme.type.log.size
                  }
                }

                // d. [store] (read-only mirror from project config)
                ColumnLayout {
                  visible: policySection.activeSubsection === "store"
                  Layout.fillWidth: true
                  spacing: Theme.space.block

                  Kicker { Layout.fillWidth: true; text: "[STORE] ARTIFACT RETENTION"; tone: Theme.secondary }

                  SurfaceFrame {
                    Layout.fillWidth: true
                    implicitHeight: storeCol.implicitHeight + Theme.space.inset * 2

                    ColumnLayout {
                      id: storeCol
                      anchors { left: parent.left; right: parent.right; top: parent.top; margins: Theme.space.inset }
                      spacing: Theme.space.row

                      FactLine {
                        key: "temp_ttl_days"
                        val: root.storeDraft.temp_ttl_days !== undefined ? String(root.storeDraft.temp_ttl_days) : "not set"
                        tone: root.storeDraft.temp_ttl_days !== undefined ? Theme.foreground : Theme.dim
                      }
                    }
                  }

                  Label {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: "Configured on the server under [store]. Storage paths and retention are read-only over the config API."
                    color: Theme.dim
                    font.pixelSize: Theme.type.log.size
                  }
                }
              }
            }
          }
        }
      }

      // COLUMN 4: Obsidian Inspector & Cross-References Column
      Rectangle {
        visible: root.showInspector
        Layout.fillHeight: true
        Layout.preferredWidth: Theme.size.cardTall + Theme.size.cardMin
        color: Theme.rail

        Rectangle {
          anchors { top: parent.top; bottom: parent.bottom; left: parent.left }
          width: 1
          color: Theme.rim
        }

        ScrollPage {
          id: inspectorScroll
          anchors.fill: parent
          contentWidth: width
          contentHeight: inspectorCol.implicitHeight + Theme.space.page * 2
          flickableDirection: Flickable.VerticalFlick

          ColumnLayout {
            id: inspectorCol
            x: Theme.space.inset
            y: Theme.space.inset
            width: Math.max(0, inspectorScroll.width - Theme.space.inset * 2)
            spacing: Theme.space.gap

            Kicker { Layout.fillWidth: true; text: "INSPECTOR"; tone: Theme.primary }

            FactLine { key: "project"; val: Omunculus.project || "none" }
            FactLine { key: "section"; val: root.section }
            FactLine { key: "selected"; val: root.creatingNew ? "(new draft)" : root.selectedKey }
            FactLine { key: "writable"; val: Omunculus.canWrite ? "yes" : "read-only"; tone: Omunculus.canWrite ? Theme.success : Theme.warning }
            FactLine { key: "revision"; val: root.revision ? root.revision.slice(0, 12) : "" }

            Kicker { Layout.fillWidth: true; text: "CONFIG INVENTORY" }
            FactLine { key: "workflows"; val: String(root.allWorkflowNames.length) }
            FactLine { key: "agents"; val: String(root.allAgentNames.length) }
            FactLine { key: "models"; val: String(root.allModelNames.length) }
            FactLine { key: "providers"; val: String(root.allProviderNames.length) }
            FactLine { key: "secrets"; val: String(Object.keys(root.doc.secrets || {}).length) }
            FactLine { key: "nodes"; val: String(root.allNodes.length) }
            FactLine { key: "projects"; val: String(Omunculus.registry && Array.isArray(Omunculus.registry.boardProjects) ? Omunculus.registry.boardProjects.length : 0) }

            Kicker { Layout.fillWidth: true; text: "SECRETS & VAULT" }
            FactLine {
              key: "omapass"
              val: root.omapass === null ? "checking" : (root.omapass.installed ? ((root.omapass.accounts || []).length + " entries") : "not installed")
              tone: root.omapass && root.omapass.installed ? Theme.success : Theme.dim
            }
            FactLine {
              key: "bound refs"
              val: String(root.secretEntries.filter(e => e.bound === true).length)
              tone: Theme.secondary
            }

            // Contextual cross-references for active section
            Kicker {
              visible: root.section === "providers" && root.draftName !== ""
              Layout.fillWidth: true
              text: "MODELS ON PROVIDER"
            }
            Label {
              visible: root.section === "providers" && root.draftName !== ""
              Layout.fillWidth: true
              text: {
                const users = root.allModelNames.filter(m => ((root.doc.models || {})[m] || {}).provider === root.draftName)
                return users.length > 0 ? users.join(", ") : "none"
              }
              color: Theme.dim
              font.pixelSize: Theme.type.log.size
              wrapMode: Text.WordWrap
            }

            Kicker {
              visible: root.section === "models" && root.draftName !== ""
              Layout.fillWidth: true
              text: "AGENTS ON MODEL"
            }
            Label {
              visible: root.section === "models" && root.draftName !== ""
              Layout.fillWidth: true
              text: {
                const users = (root.fullSetup && Array.isArray(root.fullSetup.agents) ? root.fullSetup.agents : []).filter(a => a.model === root.draftName).map(a => a.name)
                return users.length > 0 ? users.join(", ") : "none"
              }
              color: Theme.dim
              font.pixelSize: Theme.type.log.size
              wrapMode: Text.WordWrap
            }

            Kicker {
              visible: root.section === "agents" && root.draftName !== ""
              Layout.fillWidth: true
              text: "WORKFLOWS USING AGENT"
            }
            Label {
              visible: root.section === "agents" && root.draftName !== ""
              Layout.fillWidth: true
              text: {
                const flows = (root.fullSetup && Array.isArray(root.fullSetup.workflows) ? root.fullSetup.workflows : [])
                  .filter(wf => Array.isArray(wf.steps) && wf.steps.some(s => s.agent === root.draftName))
                  .map(wf => wf.name)
                return flows.length > 0 ? flows.join(", ") : "none"
              }
              color: Theme.dim
              font.pixelSize: Theme.type.log.size
              wrapMode: Text.WordWrap
            }
          }
        }
      }
    }
  }

  NewProjectDialog {
    id: newProjectDialog
    client: Omunculus.client
    onRegistered: () => {
      Omunculus.registry.loadProjects()
      root.statusNotice = "Project registered."
    }
  }
}
