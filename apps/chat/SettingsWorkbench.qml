pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "kit/client"
import "kit/ui"

// SettingsWorkbench is the unified 8/8 Settings workbench in a 4-column
// Obsidian layout (Sections | Master List | Detail Editor | Inspector) that
// collapses cleanly on medium and phone viewports. Takes zero required
// properties and reads the Omunculus singleton directly.
Rectangle {
  id: root
  objectName: "settingsWorkbench"

  property bool phone: Omunculus.phone
  property string section: "workflows"
  property string selectedKey: ""
  property string listQuery: ""
  property string toolCategory: "all"
  property bool inspectorOpen: false
  property bool mobileDetail: false

  // Live config document & auxiliary catalogs loaded from the active project.
  property var fullSetup: Omunculus.setup
  property var catalog: null
  property var omapass: null
  property bool loadingSetup: false
  property bool loadingCatalog: false
  property bool saving: false
  property string statusNotice: ""
  property string statusError: ""
  // Matches dense TextBox/Field input height so Dropdown, Chip, and IconButton align on one centerline.
  readonly property int fieldControlHeight: Theme.size.controlDense + Theme.space.row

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

  // Policy draft fields ([policy], [policy.budget], [worktree], [store]).
  property var policyDraft: ({})
  property var worktreeDraft: ({})
  property var storeDraft: ({})

  readonly property bool narrow: phone || width < 860
  readonly property bool showInspector: !narrow && inspectorOpen && width >= 1180
  readonly property var doc: fullSetup && fullSetup.document ? fullSetup.document : ({})
  readonly property string revision: fullSetup && fullSetup.revision ? String(fullSetup.revision) : ""
  readonly property var literalKeys: fullSetup && Array.isArray(fullSetup.literal_keys) ? fullSetup.literal_keys : []
  readonly property var conflictsApi: Omunculus.conflictsClient || fallbackConflicts

  readonly property var sections: [
    { key: "workflows", label: "Workflows", shortLabel: "WORKFLOWS", icon: "workflow" },
    { key: "tools", label: "Tools, MCP & Skills", shortLabel: "TOOLS & MCP", icon: "tools" },
    { key: "providers", label: "Providers & Auth", shortLabel: "PROVIDERS", icon: "key" },
    { key: "nodes", label: "Nodes", shortLabel: "NODES", icon: "server" },
    { key: "projects", label: "Projects", shortLabel: "PROJECTS", icon: "folder" },
    { key: "models", label: "Models", shortLabel: "MODELS", icon: "cpu" },
    { key: "agents", label: "Agents", shortLabel: "AGENTS", icon: "users" },
    { key: "policy", label: "Policy", shortLabel: "POLICY", icon: "shield" }
  ]

  readonly property var policySubsections: [
    { key: "core", title: "Execution & Retries", subtitle: "max_retries · max_reopens · defaults" },
    { key: "budget", title: "Budget Guardrails", subtitle: "limit_usd · warn_pct · on_exceed" },
    { key: "worktree", title: "Worktree Isolation", subtitle: "prefix · setup_hook · ports" },
    { key: "store", title: "Artifact Store", subtitle: "temp_ttl_days retention TTL" }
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
    for (const common of ["$OPENAI_API_KEY", "$ANTHROPIC_API_KEY", "$GEMINI_API_KEY", "$OPENROUTER_API_KEY"])
      pushEntry(common, "environment variable", "ENV", undefined)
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
        if (toolCategory === "mcp" || toolCategory === "secrets") continue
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
      if (toolCategory === "all" || toolCategory === "secrets") {
        const secMap = doc.secrets || {}
        for (const name of Object.keys(secMap).sort()) {
          const raw = secMap[name]
          const ref = typeof raw === "string" ? raw : (raw && (raw.uri || raw.key || raw.value) ? String(raw.uri || raw.key || raw.value) : "")
          if (match(name, ref))
            list.push({ key: "secret:" + name, title: name, subtitle: ref || "unbound secret", badge: ref !== "" ? "BOUND" : "MISSING", tone: ref !== "" ? Theme.success : Theme.warning, payload: raw, entryKind: "secret", secretName: name })
        }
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
      const nodes = Omunculus.registry && Array.isArray(Omunculus.registry.nodes) ? Omunculus.registry.nodes : []
      for (const n of nodes) {
        const target = n.kind === "http" ? (n.url || "") : (n.socket || "")
        if (match(n.id, target))
          list.push({ key: n.id, title: n.id, subtitle: target || "no target", badge: String(n.kind || "socket").toUpperCase(), tone: n.auth_configured ? Theme.success : Theme.dim, payload: n })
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
          list.push({ key: ps.key, title: ps.title, subtitle: ps.subtitle, badge: "POLICY", tone: Theme.primary })
      }
    }
    return list
  }

  readonly property bool sectionSupportsAdd:
    section === "workflows" || section === "tools" || section === "providers" || section === "projects" || section === "models" || section === "agents"

  readonly property string addButtonLabel:
    section === "workflows" ? "+ WORKFLOW"
    : section === "tools" ? "+ SECRET"
    : section === "providers" ? "+ PROVIDER"
    : section === "projects" ? "+ NEW PROJECT"
    : section === "models" ? "+ MODEL"
    : section === "agents" ? "+ AGENT"
    : ""

  function clone(obj) {
    try { return JSON.parse(JSON.stringify(obj || {})) } catch (e) { return ({}) }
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
  }

  function applyPendingTarget() {
    const target = Omunculus.pendingSettingsTarget
    if (!target)
      return
    const validSection = target.section && root.sections.some(s => s.key === target.section)
    if (validSection) {
      if (root.section !== target.section)
        root.selectSection(target.section)
      else
        root.listQuery = ""
    }
    const validToolFilters = ["all", "tools", "mcp", "skills", "secrets"]
    if (target.section === "tools" && target.subFilter && validToolFilters.indexOf(target.subFilter) >= 0)
      root.toolCategory = target.subFilter

    if (target.action === "new") {
      if (target.section === "tools" && target.subFilter === "secrets") {
        root.toolCategory = "secrets"
        root.startNewItem()
      } else if (root.sectionSupportsAdd) {
        root.startNewItem()
      }
      Omunculus.pendingSettingsTarget = null
      return
    }

    const itemNeedle = String(target.item || "").trim()
    if (itemNeedle !== "") {
      const needsSetup = root.section !== "nodes" && root.section !== "projects"
      const needsCatalog = root.section === "tools" && root.toolCategory !== "secrets"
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
      if (key.startsWith("secret:")) {
        const sName = key.slice(7)
        draftName = sName
        originalName = sName
        const raw = (doc.secrets || {})[sName]
        const uri = typeof raw === "string" ? raw : (raw && (raw.uri || raw.key || raw.value) ? String(raw.uri || raw.key || raw.value) : "")
        draft = { uri: uri }
      } else {
        draftName = key
        originalName = key
        const entry = masterItems.find(i => i.key === key)
        draft = entry && entry.payload ? clone(entry.payload) : ({})
      }
    } else if (section === "providers") {
      draftName = key
      originalName = key
      const stored = (doc.auth || {})[key]
      draft = stored ? clone(stored) : { kind: "api_key", key: "" }
    } else if (section === "models") {
      draftName = key
      originalName = key
      const stored = (doc.models || {})[key]
      const setupM = (fullSetup && Array.isArray(fullSetup.models) ? fullSetup.models : []).find(m => m.name === key)
      draft = stored ? clone(stored) : { api: (setupM && setupM.api) || "openai-completions", provider: (setupM && setupM.provider) || "", model: (setupM && setupM.model) || "" }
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
    } else if (section === "tools") {
      draftName = "api_token"
      selectedKey = "secret:__new__"
      draft = { uri: "" }
    } else if (section === "providers") {
      draftName = "new-provider"
      selectedKey = "__new__"
      draft = { kind: "api_key", key: "" }
    } else if (section === "models") {
      draftName = "new-model"
      selectedKey = "__new__"
      draft = { api: "openai-completions", provider: allProviderNames[0] || "", model: "", url: "", timeout_ms: 120000 }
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
      if (!isDelete && itemName)
        selectedKey = configSection === "secrets" ? ("secret:" + itemName) : itemName
      if (isDelete)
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

  function testNodeConnection(node) {
    if (!node)
      return
    const endpoint = node.kind === "http" ? String(node.url || "") : String(node.socket || "")
    if (endpoint === "")
      return
    const started = Date.now()
    const nextPending = Object.assign({}, nodeTests)
    nextPending[node.id] = { state: "testing", message: "Probing endpoint..." }
    nodeTests = nextPending
    Omunculus.client.http.call(endpoint, "GET", "/v1/identity", null, false, data => {
      const ms = Date.now() - started
      const next = Object.assign({}, nodeTests)
      const subj = data && data.subject ? String(data.subject) : "ok"
      next[node.id] = { state: "ok", message: "Reachable (" + ms + " ms · " + subj + ")" }
      nodeTests = next
    }, reason => {
      const next = Object.assign({}, nodeTests)
      next[node.id] = { state: "error", message: String(reason || "Unreachable") }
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

  function setWorktreeField(field, value) {
    const next = clone(worktreeDraft)
    if (value === "" || value === null || value === undefined)
      delete next[field]
    else
      next[field] = value
    worktreeDraft = next
  }

  function setStoreField(field, value) {
    const next = clone(storeDraft)
    if (value === "" || value === null || value === undefined)
      delete next[field]
    else
      next[field] = value
    storeDraft = next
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

    // Top Workbench Header Bar
    Rectangle {
      Layout.fillWidth: true
      implicitHeight: Theme.size.topbar
      color: Theme.rail

      RowLayout {
        anchors { fill: parent; leftMargin: Theme.space.inset; rightMargin: Theme.space.inset }
        spacing: Theme.space.gap

        RowLayout {
          Layout.alignment: Qt.AlignVCenter
          spacing: Theme.space.tight

          Icon {
            Layout.alignment: Qt.AlignVCenter
            name: "settings"
            size: Theme.type.cardBody.size
            color: Theme.primary
          }
          Label {
            Layout.alignment: Qt.AlignVCenter
            text: "SETTINGS"
            color: Theme.foreground
            font.bold: true
            font.pixelSize: Theme.type.tab.size
            font.letterSpacing: Theme.type.section.tracking
          }
          Label {
            visible: !root.narrow && Omunculus.project !== ""
            Layout.alignment: Qt.AlignVCenter
            text: "·"
            color: Theme.faint
            font.pixelSize: Theme.type.log.size
          }
          Label {
            visible: !root.narrow && Omunculus.project !== ""
            Layout.alignment: Qt.AlignVCenter
            Layout.minimumWidth: 0
            text: Omunculus.project
            color: Theme.dim
            font.pixelSize: Theme.type.log.size
            elide: Text.ElideRight
          }
        }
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

    // Mobile/Narrow horizontal 8-section switcher strip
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

      // COLUMN 1: 8 Settings Sections Navigation Rail (Desktop / Medium)
      Rectangle {
        visible: !root.narrow
        Layout.fillHeight: true
        Layout.preferredWidth: Theme.size.cardTall + Theme.size.control * 2
        color: Theme.rail

        ColumnLayout {
          anchors { fill: parent; topMargin: Theme.space.inset; bottomMargin: Theme.space.inset; leftMargin: Theme.space.tight; rightMargin: Theme.space.tight }
          spacing: Theme.space.row

          Item {
            Layout.fillWidth: true
            implicitHeight: Theme.size.controlDense

            Label {
              anchors { left: parent.left; right: parent.right; leftMargin: Theme.space.gap; rightMargin: Theme.space.gap; verticalCenter: parent.verticalCenter }
              text: "WORKBENCH · 8/8"
              color: Theme.faint
              font.pixelSize: Theme.type.header.size
              font.letterSpacing: Theme.type.section.tracking
              elide: Text.ElideRight
            }
          }

          Repeater {
            model: root.sections
            delegate: Rectangle {
              id: navRow
              required property var modelData
              required property int index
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
                Label {
                  Layout.alignment: Qt.AlignVCenter
                  text: String(navRow.index + 1)
                  color: navRow.active ? Theme.primary : Theme.faint
                  font.pixelSize: Theme.type.header.size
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

          Item { Layout.fillHeight: true }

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
        Layout.preferredWidth: root.narrow ? -1 : (Theme.size.cardTall + Theme.size.cardMin)
        color: Theme.surface

        ColumnLayout {
          anchors.fill: parent
          spacing: 0

          ColumnLayout {
            Layout.fillWidth: true
            Layout.topMargin: Theme.space.inset
            Layout.bottomMargin: Theme.space.gap
            Layout.leftMargin: Theme.space.gap
            Layout.rightMargin: Theme.space.gap
            spacing: Theme.space.tight

            RowLayout {
              Layout.fillWidth: true
              Layout.minimumHeight: Theme.size.controlDense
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
              Chip {
                visible: root.sectionSupportsAdd
                Layout.alignment: Qt.AlignVCenter
                tonal: true
                text: masterColumn.width < 260 ? "+ ADD" : root.addButtonLabel
                accent: Theme.primary
                onClicked: root.startNewItem()
              }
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
                  { key: "skills", label: "SKILLS" },
                  { key: "secrets", label: "SECRETS" }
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
              text: root.section === "nodes" ? "No remote nodes registered." : "No items in this section."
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
              y: Theme.space.inset
              width: Math.max(0, editorScroll.width - Theme.space.page * 2)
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
                          label: "agent"
                          Dropdown {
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
              // SECTION 2: TOOLS, MCP & SKILLS
              // ============================================================
              ColumnLayout {
                id: toolsSection
                visible: root.section === "tools"
                Layout.fillWidth: true
                spacing: Theme.space.block

                readonly property var activeEntry: root.masterItems.find(i => i.key === root.selectedKey) || null
                readonly property bool editingSecret: root.creatingNew || root.selectedKey.startsWith("secret:")

                Kicker {
                  Layout.fillWidth: true
                  text: toolsSection.editingSecret ? "SECRET REFERENCE BINDING" : "TOOL / MCP / SKILL INSPECTOR"
                  tone: Theme.primary
                }

                // Secret editor with SecretPicker
                ColumnLayout {
                  visible: toolsSection.editingSecret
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

                // Tool / MCP / Skill detail card
                Rectangle {
                  visible: !toolsSection.editingSecret && toolsSection.activeEntry !== null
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
              // SECTION 4: NODES
              // ============================================================
              ColumnLayout {
                id: nodesSection
                visible: root.section === "nodes"
                Layout.fillWidth: true
                spacing: Theme.space.block

                readonly property var activeNode: (Omunculus.registry && Array.isArray(Omunculus.registry.nodes) ? Omunculus.registry.nodes : []).find(n => n.id === root.selectedKey) || null
                readonly property var testResult: activeNode ? (root.nodeTests[activeNode.id] || null) : null
                readonly property var hostedProjects: activeNode && Omunculus.registry && Omunculus.registry.remoteProjectsByNode
                  ? (Omunculus.registry.remoteProjectsByNode[activeNode.id] || [])
                  : []

                Kicker { Layout.fillWidth: true; text: "REMOTE NODE INSPECTOR"; tone: Theme.primary }

                Rectangle {
                  visible: nodesSection.activeNode !== null
                  Layout.fillWidth: true
                  implicitHeight: nodeCardCol.implicitHeight + Theme.space.inset * 2
                  radius: Theme.radius.card
                  color: Theme.surface
                  border.color: Theme.rim
                  border.width: 1

                  ColumnLayout {
                    id: nodeCardCol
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
                        text: nodesSection.activeNode ? nodesSection.activeNode.id : ""
                        color: Theme.foreground
                        font.bold: true
                        font.pixelSize: Theme.type.cardBody.size
                        elide: Text.ElideRight
                      }
                      BadgePill {
                        Layout.alignment: Qt.AlignVCenter
                        text: nodesSection.activeNode ? String(nodesSection.activeNode.kind || "socket").toUpperCase() : ""
                        tone: Theme.secondary
                      }
                      BadgePill {
                        Layout.alignment: Qt.AlignVCenter
                        text: nodesSection.activeNode && nodesSection.activeNode.auth_configured ? "AUTH READY" : "NO AUTH"
                        tone: nodesSection.activeNode && nodesSection.activeNode.auth_configured ? Theme.success : Theme.warning
                      }
                    }

                    FactLine {
                      key: "target"
                      val: nodesSection.activeNode
                        ? (nodesSection.activeNode.kind === "http" ? String(nodesSection.activeNode.url || "") : String(nodesSection.activeNode.socket || ""))
                        : ""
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
                        onClicked: Omunculus.registry.loadNodes()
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

                Label {
                  visible: nodesSection.activeNode === null
                  Layout.fillWidth: true
                  text: "No peer nodes returned by /v1/nodes. Configure remote HTTP or socket nodes in the server registry to inspect and test them here."
                  color: Theme.dim
                  font.pixelSize: Theme.type.body.size
                  wrapMode: Text.WordWrap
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

                RowLayout {
                  Layout.fillWidth: true
                  spacing: Theme.space.gap
                  Kicker { Layout.fillWidth: true; Layout.alignment: Qt.AlignVCenter; text: "PROJECT BASE SETTINGS"; tone: Theme.primary }
                  TraceButton {
                    Layout.alignment: Qt.AlignVCenter
                    role: "primary"
                    dense: true
                    icon: "plus"
                    text: "NEW PROJECT"
                    onClicked: newProjectDialog.open()
                  }
                }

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
                        onClicked: root.setDraftField("api", modelData)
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
                    label: "provider"
                    Dropdown {
                      Layout.alignment: Qt.AlignVCenter
                      options: [""].concat(root.allProviderNames)
                      current: String(root.draft.provider || "")
                      describe: v => v === "" ? "none" : v
                      onPicked: v => root.setDraftField("provider", v)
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
              // SECTION 8: POLICY ([policy], [policy.budget], [worktree], [store])
              // ============================================================
              ColumnLayout {
                visible: root.section === "policy"
                Layout.fillWidth: true
                spacing: Theme.space.block

                // 8a. Core [policy]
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

                // 8b. [policy.budget]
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

                // 8c. [worktree]
                Kicker { Layout.fillWidth: true; text: "[WORKTREE] ISOLATION"; tone: Theme.secondary }
                GridLayout {
                  Layout.fillWidth: true
                  columns: editorCol.width < 420 ? 1 : 2
                  columnSpacing: Theme.space.gap
                  rowSpacing: Theme.space.gap

                  Field {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    label: "prefix"
                    value: String(root.worktreeDraft.prefix || "")
                    placeholder: "work/"
                    onEdited: text => root.setWorktreeField("prefix", text.trim())
                  }
                  Field {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    label: "setup_hook"
                    value: String(root.worktreeDraft.setup_hook || "")
                    placeholder: "scripts/worktree-setup"
                    onEdited: text => root.setWorktreeField("setup_hook", text.trim())
                  }
                  Field {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    label: "port_start"
                    value: root.worktreeDraft.port_start !== undefined ? String(root.worktreeDraft.port_start) : ""
                    placeholder: "4100"
                    onEdited: text => root.setWorktreeField("port_start", text.trim() === "" ? null : Number(text.trim()))
                  }
                  Field {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    label: "port_end"
                    value: root.worktreeDraft.port_end !== undefined ? String(root.worktreeDraft.port_end) : ""
                    placeholder: "4199"
                    onEdited: text => root.setWorktreeField("port_end", text.trim() === "" ? null : Number(text.trim()))
                  }
                }

                // 8d. [store]
                Kicker { Layout.fillWidth: true; text: "[STORE] ARTIFACT RETENTION"; tone: Theme.secondary }
                Field {
                  Layout.fillWidth: true
                  label: "temp_ttl_days"
                  value: root.storeDraft.temp_ttl_days !== undefined ? String(root.storeDraft.temp_ttl_days) : ""
                  placeholder: "7"
                  onEdited: text => root.setStoreField("temp_ttl_days", text.trim() === "" ? null : Number(text.trim()))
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
            FactLine { key: "nodes"; val: String(Omunculus.registry && Array.isArray(Omunculus.registry.nodes) ? Omunculus.registry.nodes.length : 0) }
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
