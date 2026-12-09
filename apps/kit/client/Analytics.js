.pragma library

// Aggregates multiple GET /v1/analytics payloads across the local server and
// registered peer nodes into one unified AnalyticsView report structure.

function emptyTotals() {
  return {
    spend_usd: 0,
    input_tokens: 0,
    output_tokens: 0,
    cache_read_tokens: 0,
    runs: 0,
    works: 0,
    done_works: 0,
    artifacts: 0,
    saved_artifacts: 0,
    temp_artifacts: 0,
    commits: 0,
    lines_added: 0,
    lines_removed: 0
  }
}

function num(value) {
  const n = Number(value)
  return isFinite(n) ? n : 0
}

function merge(reports) {
  const list = Array.isArray(reports) ? reports : []
  const totals = emptyTotals()
  const agentMap = {}
  const projectMap = {}
  const modelMap = {}
  const dailyMap = {}
  const resources = []

  const totalKeys = Object.keys(totals)

  for (let i = 0; i < list.length; i++) {
    const entry = list[i] || {}
    const nodeId = String(entry.nodeId || "")
    const rep = entry.report || {}
    const t = rep.totals || {}

    for (let k = 0; k < totalKeys.length; k++) {
      const key = totalKeys[k]
      totals[key] += num(t[key])
    }

    const agents = Array.isArray(rep.top_agents) ? rep.top_agents : []
    for (let j = 0; j < agents.length; j++) {
      const a = agents[j] || {}
      const agent = String(a.agent || "")
      const projectId = String(a.project_id || "")
      const model = String(a.model || "")
      const ak = agent + "::" + projectId + "::" + model
      if (!agentMap[ak]) {
        agentMap[ak] = {
          agent: agent,
          project_id: projectId,
          model: model,
          runs: 0,
          works: 0,
          spend_usd: 0,
          tokens: 0
        }
      }
      agentMap[ak].runs += num(a.runs)
      agentMap[ak].works += num(a.works)
      agentMap[ak].spend_usd += num(a.spend_usd)
      agentMap[ak].tokens += num(a.tokens)
    }

    const projects = Array.isArray(rep.top_projects) ? rep.top_projects : []
    for (let j = 0; j < projects.length; j++) {
      const p = projects[j] || {}
      const projectId = String(p.project_id || "")
      const pk = (nodeId !== "" ? nodeId + "::" : "") + projectId
      if (!projectMap[pk]) {
        projectMap[pk] = {
          project_id: projectId,
          node_id: nodeId,
          runs: 0,
          works: 0,
          spend_usd: 0,
          artifacts: 0,
          rss_bytes: 0,
          peak_rss_bytes: 0,
          cpu_ms: 0
        }
      }
      projectMap[pk].runs += num(p.runs)
      projectMap[pk].works += num(p.works)
      projectMap[pk].spend_usd += num(p.spend_usd)
      projectMap[pk].artifacts += num(p.artifacts)
      projectMap[pk].rss_bytes += num(p.rss_bytes)
      projectMap[pk].cpu_ms += num(p.cpu_ms)
      projectMap[pk].peak_rss_bytes = Math.max(projectMap[pk].peak_rss_bytes, num(p.peak_rss_bytes))
    }

    const models = Array.isArray(rep.top_models) ? rep.top_models : []
    for (let j = 0; j < models.length; j++) {
      const m = models[j] || {}
      const model = String(m.model || "")
      const provider = String(m.provider || "")
      const mk = model + "::" + provider
      if (!modelMap[mk]) {
        modelMap[mk] = {
          model: model,
          provider: provider,
          calls: 0,
          tokens: 0,
          spend_usd: 0,
          _cacheWeightSum: 0,
          _tokenWeight: 0
        }
      }
      const mTokens = num(m.tokens)
      const weight = mTokens > 0 ? mTokens : 1
      modelMap[mk].calls += num(m.calls)
      modelMap[mk].tokens += mTokens
      modelMap[mk].spend_usd += num(m.spend_usd)
      modelMap[mk]._cacheWeightSum += num(m.cache_hit_pct) * weight
      modelMap[mk]._tokenWeight += weight
    }

    const daily = Array.isArray(rep.daily) ? rep.daily : []
    for (let j = 0; j < daily.length; j++) {
      const d = daily[j] || {}
      const date = String(d.date || "")
      if (date === "")
        continue
      if (!dailyMap[date]) {
        dailyMap[date] = { date: date, runs: 0, works: 0, spend_usd: 0 }
      }
      dailyMap[date].runs += num(d.runs)
      dailyMap[date].works += num(d.works)
      dailyMap[date].spend_usd += num(d.spend_usd)
    }

    const resRows = Array.isArray(rep.resources) ? rep.resources : []
    for (let j = 0; j < resRows.length; j++) {
      const r = resRows[j] || {}
      resources.push({
        project_id: String(r.project_id || ""),
        node_id: nodeId,
        active_processes: num(r.active_processes),
        rss_bytes: num(r.rss_bytes),
        peak_rss_bytes: num(r.peak_rss_bytes),
        cpu_ms: num(r.cpu_ms)
      })
    }
  }

  const topAgents = Object.values(agentMap).sort((a, b) => (b.spend_usd - a.spend_usd) || (b.runs - a.runs))
  const topProjects = Object.values(projectMap).sort((a, b) => (b.spend_usd - a.spend_usd) || (b.runs - a.runs))
  const topModels = Object.values(modelMap)
    .map(m => ({
      model: m.model,
      provider: m.provider,
      calls: m.calls,
      tokens: m.tokens,
      spend_usd: m.spend_usd,
      cache_hit_pct: m._tokenWeight > 0 ? Math.round((m._cacheWeightSum / m._tokenWeight) * 10) / 10 : 0
    }))
    .sort((a, b) => (b.spend_usd - a.spend_usd) || (b.tokens - a.tokens))
  const dailyList = Object.values(dailyMap).sort((a, b) => a.date.localeCompare(b.date))
  resources.sort((a, b) => (b.peak_rss_bytes - a.peak_rss_bytes) || (b.rss_bytes - a.rss_bytes))

  return {
    totals: totals,
    top_agents: topAgents,
    top_projects: topProjects,
    top_models: topModels,
    daily: dailyList,
    resources: resources
  }
}
