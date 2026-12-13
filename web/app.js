/* Second-Source Frontend — Live SCO CE API + Interactive Read-Only Snapshot Replay */
(function () {
  "use strict";

  const state = {
    replayMode: false,
    snapshot: null,
    overview: null,
    optimization: null,
    scoKpis: null,
    transient: null,
  };

  const $ = (id) => document.getElementById(id);
  const fmtMoney = (n) =>
    "$" + Number(n || 0).toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const fmtInt = (n) => Number(n || 0).toLocaleString("en-US");
  const esc = (s) =>
    String(s ?? "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");

  function toast(msg) {
    const el = $("toast");
    el.textContent = msg;
    el.classList.remove("hidden");
    clearTimeout(toast._t);
    toast._t = setTimeout(() => el.classList.add("hidden"), 3600);
  }

  async function apiJson(path, options = {}) {
    const res = await fetch(path, options);
    const data = await res.json();
    if (!res.ok) {
      throw new Error(data.error || `HTTP ${res.status}`);
    }
    return data;
  }

  // Client-side mirror of SecondSource.Engine.Optimizer for Read-Only Snapshot Replay Mode
  function replayOptimize(budgetCap, maxLeadHours, requireMoistureSafe) {
    const snap = state.snapshot;
    const baseShortages = (snap.optimizationBase.shortages || []).map((s) => ({ ...s }));
    const quotes = snap.quotes || [];
    const byPart = {};
    for (const q of quotes) {
      (byPart[q.productId] = byPart[q.productId] || []).push(q);
    }

    let remaining = Number(budgetCap);
    let totalSpend = 0;
    let totalPremium = 0;
    let totalRev = 0;
    let totalUnits = 0;
    let acuteCovered = 0;
    const totalAcute = baseShortages.reduce((a, s) => a + (s.acuteShortfallUnits || 0), 0);
    const recs = [];

    for (const sh of baseShortages) {
      const need = sh.targetOrderUnits;
      if (need <= 0 || remaining <= 0) {
        sh.coveredUnits = 0;
        sh.uncoveredUnits = need;
        continue;
      }
      const cands = (byPart[sh.productId] || [])
        .filter((q) => q.leadTimeHours <= maxLeadHours)
        .filter((q) => !(requireMoistureSafe && sh.moistureSensitive && !q.moistureSafePack))
        .map((q) => {
          const estQty = Math.max(Math.min(need, q.maxCapacityUnits), q.moqUnits);
          const eff = q.unitPriceUSD + q.rushFreightUSD / Math.max(estQty, 1);
          const score = eff / Math.max(q.reliabilityPct / 100, 0.5);
          return { score, q };
        })
        .sort((a, b) => a.score - b.score);

      let covered = 0;
      const partRecs = [];
      for (const { q } of cands) {
        let still = need - covered;
        if (still <= 0) break;
        if (still < q.moqUnits && partRecs.length > 0) {
          const trim = q.moqUnits - still;
          const prev = partRecs[partRecs.length - 1];
          if (prev.rec.orderQuantity - trim >= prev.q.moqUnits) {
            const newPrevQty = prev.rec.orderQuantity - trim;
            const newPrevCost = Math.round((newPrevQty * prev.q.unitPriceUSD + prev.q.rushFreightUSD) * 100) / 100;
            const costDiff = Math.round((prev.rec.totalCostUSD - newPrevCost) * 100) / 100;
            const nextMoqCost = Math.round((q.moqUnits * q.unitPriceUSD + q.rushFreightUSD) * 100) / 100;
            if (Math.round((remaining + costDiff) * 100) / 100 >= nextMoqCost) {
              const newPrevBase = Math.round(newPrevQty * sh.primaryUnitCostUSD * 100) / 100;
              const newPrevPrem = Math.round(Math.max(0, newPrevCost - newPrevBase) * 100) / 100;
              const unitProxyPrev = sh.maxBasketPriceProxyUSD || sh.revenuePerUnitUSD || 0;
              const newPrevProxy = Math.round(newPrevQty * unitProxyPrev * 100) / 100;

              remaining = Math.round((remaining + costDiff) * 100) / 100;
              totalSpend = Math.round((totalSpend - costDiff) * 100) / 100;
              totalPremium = Math.round((totalPremium - (prev.rec.emergencyPremiumUSD - newPrevPrem)) * 100) / 100;
              totalRev = Math.round((totalRev - (prev.rec.affectedOrderExposureProxyUSD - newPrevProxy)) * 100) / 100;
              totalUnits -= trim;
              covered -= trim;

              prev.rec.orderQuantity = newPrevQty;
              prev.rec.usefulUnitsCovered = newPrevQty;
              prev.rec.totalCostUSD = newPrevCost;
              prev.rec.emergencyPremiumUSD = newPrevPrem;
              prev.rec.affectedOrderExposureProxyUSD = newPrevProxy;
              still = need - covered;
            }
          }
        }
        const remCents = Math.round((remaining - q.rushFreightUSD) * 100);
        const unitCents = Math.round(q.unitPriceUSD * 100);
        const maxAff = remCents >= 0 && unitCents > 0 ? Math.floor(remCents / unitCents) : 0;
        if (maxAff < q.moqUnits) continue;
        let desired = Math.min(still, q.maxCapacityUnits);
        if (desired < q.moqUnits) desired = Math.min(q.moqUnits, q.maxCapacityUnits);
        const qty = Math.min(desired, maxAff);
        if (qty < q.moqUnits) continue;

        const lineCost = Math.round((qty * q.unitPriceUSD + q.rushFreightUSD) * 100) / 100;
        const baseCost = Math.round(qty * sh.primaryUnitCostUSD * 100) / 100;
        const premium = Math.round(Math.max(0, lineCost - baseCost) * 100) / 100;
        const useful = Math.min(qty, still);
        const unitProxy = sh.maxBasketPriceProxyUSD || sh.revenuePerUnitUSD || 0;
        const exposureProxy = Math.round(useful * unitProxy * 100) / 100;

        remaining = Math.round((remaining - lineCost) * 100) / 100;
        totalSpend = Math.round((totalSpend + lineCost) * 100) / 100;
        totalPremium = Math.round((totalPremium + premium) * 100) / 100;
        totalRev = Math.round((totalRev + exposureProxy) * 100) / 100;
        totalUnits += qty;
        covered += useful;

        const recObj = {
          quoteId: q.quoteId,
          productId: sh.productId,
          productName: sh.productName,
          severity: sh.severity,
          backupSupplierId: q.backupSupplierId,
          backupSupplierName: q.backupSupplierName,
          region: q.region,
          orderQuantity: qty,
          usefulUnitsCovered: useful,
          unitPriceUSD: q.unitPriceUSD,
          primaryUnitCostUSD: sh.primaryUnitCostUSD,
          rushFreightUSD: q.rushFreightUSD,
          totalCostUSD: lineCost,
          emergencyPremiumUSD: premium,
          affectedOrderExposureProxyUSD: exposureProxy,
          leadTimeHours: q.leadTimeHours,
          reliabilityPct: q.reliabilityPct,
          moistureSafePack: q.moistureSafePack,
          quoteExpiresAtUTC: q.expiresAtUTC,
          contactChannel: q.contactChannel,
        };
        recs.push(recObj);
        partRecs.push({ rec: recObj, q });
      }
      sh.coveredUnits = covered;
      sh.uncoveredUnits = Math.max(0, need - covered);
      if (sh.severity === "critical") {
        acuteCovered += Math.min(covered, sh.acuteShortfallUnits);
      }
    }

    const maxLeadSelected = recs.reduce((m, r) => Math.max(m, r.leadTimeHours), 0);
    const avgLeadSelected = recs.length
      ? Math.round((recs.reduce((acc, r) => acc + r.leadTimeHours, 0) / recs.length) * 10) / 10
      : 0;

    return {
      parameters: { budgetCapUSD: budgetCap, maxLeadHours, requireMoistureSafe, asOf: "2026-12-11" },
      summary: {
        activeQuotesEvaluated: quotes.length,
        recommendationsCount: recs.length,
        totalUnitsOrdered: totalUnits,
        totalEmergencySpendUSD: totalSpend,
        remainingBudgetUSD: remaining,
        emergencyPremiumUSD: totalPremium,
        maxSelectedLeadHours: maxLeadSelected,
        avgSelectedLeadHours: avgLeadSelected,
        affectedOrderExposureProxyUSD: totalRev,
        acuteShortfallUnits: totalAcute,
        acuteShortfallCoveredUnits: acuteCovered,
        acuteCoveragePct: totalAcute > 0 ? Math.round((1000 * acuteCovered) / totalAcute) / 10 : 100,
      },
      shortages: baseShortages,
      recommendations: recs,
    };
  }

  function renderOverview() {
    const ov = state.overview;
    if (!ov) return;
    const k = ov.kpis;
    $("kpi-otd").textContent = `${k.overallSupplierOnTimePct}%`;
    $("kpi-otd-sub").textContent = `6 primary suppliers · ${ov.suppliers.filter((s) => s.onTimePct < 70).length} below 70%`;
    $("kpi-expiring").textContent = `${k.expiringInventoryPct}%`;
    $("kpi-expiring-sub").textContent = `${fmtInt(k.expiringOrExpiredUnits)} of ${fmtInt(k.totalInventoryUnits)} units`;
    $("kpi-late-so").textContent = fmtInt(k.lateSalesOrders);
    $("kpi-late-so-sub").textContent = `${fmtInt(k.openSalesOrders)} open sales orders`;
    $("kpi-revenue").textContent = fmtMoney(k.totalRevenueUSD);
    $("kpi-revenue-sub").textContent = `${ov.revenueByProduct.length} holiday gift baskets`;
    $("kpi-humidity").textContent = `${k.humidityHighRiskHours}h`;
    $("kpi-humidity-sub").textContent = `Peak ${k.peakHumidityPct}% RH · ${k.openIssuesCount} SCO issue(s)`;

    // Suppliers table (Task 1)
    $("tbl-suppliers").innerHTML = ov.suppliers
      .map((s) => {
        const badge =
          s.onTimePct < 70 ? "badge-danger" : s.onTimePct < 90 ? "badge-warn" : "badge-good";
        return `<tr>
          <td><strong>${esc(s.supplierName)}</strong><br/><small class="muted">${esc(s.supplierId)}</small></td>
          <td>${esc(s.supplierType)}</td>
          <td>${fmtInt(s.deliveredPOs)}</td>
          <td>${fmtInt(s.onTimePOs)}</td>
          <td>${fmtInt(s.latePOs)}</td>
          <td><span class="badge ${badge}">${s.onTimePct}%</span></td>
          <td>${s.avgLateDays}d</td>
          <td>${fmtInt(s.openPastDuePOs)}</td>
          <td>${fmtMoney(s.openRiskValueUSD)}</td>
        </tr>`;
      })
      .join("");

    // Revenue table (Task 4)
    $("tbl-revenue").innerHTML = ov.revenueByProduct
      .map(
        (r) => `<tr>
        <td><strong>${esc(r.productName)}</strong><br/><small class="muted">${esc(r.productId)}</small></td>
        <td>${esc(r.family)}</td>
        <td><strong>${fmtMoney(r.totalRevenueUSD)}</strong></td>
        <td>${fmtMoney(r.openRevenueUSD)}</td>
        <td>${fmtInt(r.openUnits)}</td>
        <td>${r.lateOrderLines > 0 ? `<span class="badge badge-danger">${fmtInt(r.lateOrderLines)}</span>` : "0"}</td>
      </tr>`
      )
      .join("");

    // Humidity chart & table (Task 3)
    const readings = ov.humidity.readings || [];
    $("humidity-chart").innerHTML = readings
      .slice(0, 24)
      .map((r) => {
        const h = Math.max(10, Math.min(100, Math.round(r.relativeHumidityPct)));
        const hrLabel = (r.forecastHourUTC || "").slice(11, 16);
        return `<div class="bar-col" title="${esc(r.forecastHourUTC)}: ${r.relativeHumidityPct}% RH">
          <span class="bar-val">${Math.round(r.relativeHumidityPct)}</span>
          <div class="bar-fill ${r.isHighRisk ? "risk" : ""}" style="height:${h}%"></div>
          <span class="bar-lbl">${esc(hrLabel)}</span>
        </div>`;
      })
      .join("");

    $("tbl-humidity").innerHTML = readings
      .slice(0, 16)
      .map(
        (r) => `<tr>
        <td><code>${esc(r.forecastHourUTC)}</code></td>
        <td><strong>${r.relativeHumidityPct}%</strong></td>
        <td>${r.temperatureC}&deg;C</td>
        <td>${r.isHighRisk ? '<span class="badge badge-danger">High Risk</span>' : '<span class="badge badge-good">Normal</span>'}</td>
        <td><small>${esc(r.source)}</small></td>
      </tr>`
      )
      .join("");

    // Issues table (Task 3)
    $("tbl-issues").innerHTML =
      ov.issues.length === 0
        ? `<tr><td colspan="5" class="muted">No SC.Data.Issue records yet.</td></tr>`
        : ov.issues
            .map(
              (i) => `<tr>
            <td><code>${esc(i.uid)}</code></td>
            <td><span class="badge badge-info">${esc(i.category)}</span></td>
            <td>P${esc(i.severity)}</td>
            <td><span class="badge ${i.status === "open" ? "badge-danger" : "badge-warn"}">${esc(i.status)}</span></td>
            <td>${esc(i.description)}</td>
          </tr>`
            )
            .join("");

    // Decisions table
    $("tbl-decisions").innerHTML =
      ov.decisions.length === 0
        ? `<tr><td colspan="5" class="muted">No backup POs committed yet. Click "Log Decision" on a recommendation.</td></tr>`
        : ov.decisions
            .map(
              (d) => `<tr>
            <td><code>${esc(d.decisionId)}</code></td>
            <td><strong>${esc(d.productId)}</strong> · ${esc(d.backupSupplierName)}</td>
            <td>${fmtInt(d.orderQuantity)}</td>
            <td>${fmtMoney(d.totalCostUSD)}</td>
            <td><code>${esc(d.linkedIssueId)}</code></td>
          </tr>`
            )
            .join("");

    // Populate FEFO dropdown once
    const sel = $("inp-fefo-item");
    if (sel.options.length === 0) {
      sel.innerHTML = ov.inventoryHealth
        .map((it) => `<option value="${esc(it.productId)}">${esc(it.productId)} — ${esc(it.productName)}</option>`)
        .join("");
    }
  }

  function renderOptimization() {
    const opt = state.optimization;
    if (!opt) return;
    const s = opt.summary;
    $("kpi-roi").textContent = `${s.acuteCoveragePct}%`;
    $("kpi-roi-sub").textContent = `${fmtInt(s.acuteShortfallCoveredUnits)}/${fmtInt(s.acuteShortfallUnits)} units · ${fmtMoney(s.totalEmergencySpendUSD)} · ≤${s.maxSelectedLeadHours}h`;

    $("opt-summary-strip").innerHTML = `
      <div class="stat-box"><span>Acute Shortfall Covered</span><strong style="color:var(--good)">${s.acuteCoveragePct}% (${fmtInt(s.acuteShortfallCoveredUnits)}/${fmtInt(s.acuteShortfallUnits)})</strong></div>
      <div class="stat-box"><span>Proposed Spend</span><strong>${fmtMoney(s.totalEmergencySpendUSD)}</strong></div>
      <div class="stat-box"><span>Already Committed</span><strong>${fmtMoney(s.committedSpendUSD)}</strong></div>
      <div class="stat-box"><span>Budget Left After Plan</span><strong>${fmtMoney(s.remainingBudgetUSD)}</strong></div>
      <div class="stat-box"><span>Emergency Premium</span><strong>+${fmtMoney(s.emergencyPremiumUSD)}</strong></div>
      <div class="stat-box"><span>Max / Avg Lead Time</span><strong>${s.maxSelectedLeadHours}h / ${s.avgSelectedLeadHours}h</strong></div>
      <div class="stat-box"><span>Order Exposure (Proxy*)</span><strong>${fmtMoney(s.affectedOrderExposureProxyUSD)}</strong></div>
      <div class="stat-box"><span>Active Transient Quotes</span><strong>${fmtInt(s.activeQuotesEvaluated)}</strong></div>
    `;

    $("tbl-recommendations").innerHTML =
      opt.recommendations.length === 0
        ? `<tr><td colspan="8" class="muted">No backup quotes satisfy current budget, lead-time, and moisture-safe constraints.</td></tr>`
        : opt.recommendations
            .map(
              (r, idx) => `<tr>
            <td><strong>${esc(r.productName)}</strong><br/><small class="muted">${esc(r.productId)} · ${r.moistureSafePack ? "Dry-Pack" : "Std Pack"}</small></td>
            <td>${esc(r.backupSupplierName)}<br/><small class="muted">${esc(r.region)} · ${r.reliabilityPct}% OTD</small></td>
            <td><strong>${fmtInt(r.orderQuantity)}</strong><br/><small class="muted">${fmtInt(r.usefulUnitsCovered)} useful</small></td>
            <td>${fmtMoney(r.totalCostUSD)}<br/><small class="muted">${fmtMoney(r.unitPriceUSD)}/u + ${fmtMoney(r.rushFreightUSD)} rush</small></td>
            <td>+${fmtMoney(r.emergencyPremiumUSD)}</td>
            <td>${fmtMoney(r.affectedOrderExposureProxyUSD)}<br/><small class="muted">non-additive*</small></td>
            <td>${r.leadTimeHours}h</td>
            <td><button class="btn btn-primary btn-sm" data-commit-idx="${idx}" ${state.replayMode ? "disabled title='Read-only snapshot demo'" : ""}>Log Decision</button></td>
          </tr>`
            )
            .join("");

    $("tbl-shortages").innerHTML = opt.shortages
      .map((sh) => {
        const sevBadge = sh.severity === "critical" ? "badge-danger" : "badge-warn";
        return `<tr>
          <td><strong>${esc(sh.productName)}</strong><br/><small class="muted">${esc(sh.productId)} <span class="badge ${sevBadge}">${esc(sh.severity)}</span></small></td>
          <td>${fmtInt(sh.openOrderDemand)}</td>
          <td>${fmtInt(sh.fefoShippable)}</td>
          <td><strong>${fmtInt(sh.acuteShortfallUnits)}</strong></td>
          <td>${fmtInt(sh.coveredUnits)}</td>
          <td>${fmtMoney(sh.maxBasketPriceProxyUSD || sh.revenuePerUnitUSD || 0)}</td>
        </tr>`;
      })
      .join("");
  }

  function renderScoKpis() {
    const el = $("sco-kpi-list");
    const data = state.scoKpis;
    if (!data || !data.kpis || data.kpis.length === 0) {
      el.innerHTML = `<p class="muted">No registered SCO Business KPIs returned.</p>`;
      return;
    }
    el.innerHTML = data.kpis
      .map(
        (k) => `<div class="kpi-feed-item">
        <div><strong>${esc(k.label)}</strong> <code>${esc(k.name)}</code> <span class="badge ${k.httpStatus === 200 ? "badge-good" : "badge-warn"}">HTTP ${k.httpStatus}</span></div>
        <div class="muted">${esc(k.description)} · Cube: <code>${esc(k.cube)}</code> (${esc(k.measure)})</div>
        <pre>${esc(JSON.stringify(k.value, null, 2))}</pre>
      </div>`
      )
      .join("");
  }

  function renderTransient() {
    const tr = state.transient;
    if (!tr) return;
    const t = tr.scheduledTask || {};
    $("transient-meta").innerHTML = `
      <div class="stat-box"><span>Community Idea</span><strong>${esc(tr.ideaId)}</strong></div>
      <div class="stat-box"><span>Scheduled IRIS Task</span><strong>${t.scheduled ? `Active (every ${t.intervalMinutes}m)` : "Not Scheduled"}</strong></div>
      <div class="stat-box"><span>SpotQuote Rows</span><strong>${fmtInt(tr.classes[0]?.totalRows)} (${fmtInt(tr.classes[0]?.expiredRows)} expired)</strong></div>
      <div class="stat-box"><span>HumidityReading Rows</span><strong>${fmtInt(tr.classes[1]?.totalRows)} (${fmtInt(tr.classes[1]?.expiredRows)} expired)</strong></div>
    `;
    $("tbl-transient").innerHTML = (tr.quotes || [])
      .map(
        (q) => `<tr>
        <td><code>${esc(q.quoteId)}</code></td>
        <td>${esc(q.backupSupplierName)}</td>
        <td>${esc(q.productId)}</td>
        <td><code>${esc(q.transientRule)}</code></td>
        <td><small>${esc(q.createdAtUTC)}</small></td>
        <td><small>${esc(q.expiresAtUTC)}</small></td>
        <td>${q.isExpired ? '<span class="badge badge-danger">Expired (ready to purge)</span>' : `<span class="badge badge-good">Active (${fmtInt(q.remainingSeconds)}s left)</span>`}</td>
      </tr>`
      )
      .join("");
  }

  function renderFefoResult(res) {
    const lot = res.nextExpiringShippableLot;
    $("fefo-result").innerHTML = `
      <div class="summary-strip">
        <div class="stat-box"><span>Next Shippable FEFO Lot</span><strong>${lot ? esc(lot.lotId.slice(0, 14)) + "..." : "NONE AVAILABLE"}</strong></div>
        <div class="stat-box"><span>Expiration Date</span><strong>${lot ? esc(lot.expirationDate) : "—"}</strong></div>
        <div class="stat-box"><span>Lot Quantity</span><strong>${lot ? fmtInt(lot.quantity) + " " + esc(lot.uom) : "0"}</strong></div>
        <div class="stat-box"><span>Total Shippable (&gt;${res.minShelfDays}d)</span><strong style="color:var(--good)">${fmtInt(res.shippableQuantity)}</strong></div>
        <div class="stat-box"><span>Skipped (&le;${res.minShelfDays}d)</span><strong style="color:var(--warn)">${fmtInt(res.skippedTooSoonQuantity)}</strong></div>
        <div class="stat-box"><span>Skipped (Expired)</span><strong style="color:var(--danger)">${fmtInt(res.skippedExpiredQuantity)}</strong></div>
      </div>
      <pre style="margin-top:12px;font-size:12px;background:#0f172a;color:#e2e8f0;padding:12px;border-radius:8px;overflow-x:auto;max-height:260px;">${esc(JSON.stringify(res, null, 2))}</pre>
    `;
  }

  async function runOptimization() {
    const budget = Number($("inp-budget").value);
    const maxLead = Number($("inp-lead").value);
    const moisture = $("inp-moisture").checked ? 1 : 0;
    $("lbl-budget").textContent = "$" + fmtInt(budget);
    $("lbl-lead").textContent = `${maxLead}h`;

    if (state.replayMode) {
      state.optimization = replayOptimize(budget, maxLead, Boolean(moisture));
    } else {
      state.optimization = await apiJson(
        `/api/optimize?budget=${budget}&maxLeadHours=${maxLead}&requireMoistureSafe=${moisture}`
      );
    }
    renderOptimization();
  }

  async function runFefoQuery() {
    const item = $("inp-fefo-item").value || "PART001";
    const input = $("inp-fefo-days");
    if (!input.reportValidity()) return;
    const days = Number(input.value || 21);
    if (state.replayMode) {
      const pre = state.snapshot.fefoByProduct[item];
      const all = [...pre.shippableLots, ...pre.skippedTooSoonLots, ...pre.skippedExpiredLots];
      const ship = all.filter(lot => lot.daysUntilExpiration > days)
        .map(lot => ({ ...lot, status: "shippable" }))
        .sort((a, b) => a.expirationDate.localeCompare(b.expirationDate));
      const soon = all.filter(lot => lot.daysUntilExpiration > 0 && lot.daysUntilExpiration <= days)
        .map(lot => ({ ...lot, status: "expiring_too_soon" }))
        .sort((a, b) => a.expirationDate.localeCompare(b.expirationDate));
      const cutoff = new Date(pre.asOf + "T00:00:00Z");
      cutoff.setUTCDate(cutoff.getUTCDate() + days);
      renderFefoResult({
        ...pre,
        cutoffDate: cutoff.toISOString().slice(0, 10),
        minShelfDays: days,
        nextExpiringShippableLot: ship[0] || null,
        shippableLotCount: ship.length,
        shippableQuantity: ship.reduce((sum, lot) => sum + lot.quantity, 0),
        skippedTooSoonCount: soon.length,
        skippedTooSoonQuantity: soon.reduce((sum, lot) => sum + lot.quantity, 0),
        shippableLots: ship,
        skippedTooSoonLots: soon,
      });
      return;
    }
    const res = await apiJson(`/api/lots/next-expiring/${encodeURIComponent(item)}?minShelfDays=${days}`);
    renderFefoResult(res);
  }

  async function loadAllLive() {
    const [ov, kpis, tr] = await Promise.all([
      apiJson("/api/overview"),
      apiJson("/api/sco-kpis"),
      apiJson("/api/transient/status"),
    ]);
    state.overview = ov;
    state.scoKpis = kpis;
    state.transient = tr;
    renderOverview();
    renderScoKpis();
    renderTransient();
    await runOptimization();
    await runFefoQuery();
  }

  async function init() {
    // Tab switching
    document.querySelectorAll(".tab").forEach((btn) => {
      btn.addEventListener("click", () => {
        document.querySelectorAll(".tab").forEach((b) => b.classList.remove("active"));
        document.querySelectorAll(".panel").forEach((p) => p.classList.remove("active"));
        btn.classList.add("active");
        $("panel-" + btn.dataset.tab).classList.add("active");
      });
    });

    $("inp-budget").addEventListener("input", () => {
      $("lbl-budget").textContent = "$" + fmtInt($("inp-budget").value);
    });
    $("inp-budget").addEventListener("change", () => runOptimization().catch((e) => toast(e.message)));
    $("inp-lead").addEventListener("change", () => runOptimization().catch((e) => toast(e.message)));
    $("inp-moisture").addEventListener("change", () => runOptimization().catch((e) => toast(e.message)));
    $("btn-run-opt").addEventListener("click", () => runOptimization().catch((e) => toast(e.message)));
    $("btn-fefo-query").addEventListener("click", () => runFefoQuery().catch((e) => toast(e.message)));
    $("inp-fefo-item").addEventListener("change", () => runFefoQuery().catch((e) => toast(e.message)));

    $("btn-refresh-all").addEventListener("click", () => {
      if (state.replayMode) {
        toast("Read-only Monday snapshot mode — run Docker Compose locally for live SCO writes.");
        return;
      }
      loadAllLive()
        .then(() => toast("Refreshed live data from InterSystems SCO CE."))
        .catch((e) => toast(e.message));
    });

    $("tbl-recommendations").addEventListener("click", async (ev) => {
      const btn = ev.target.closest("button[data-commit-idx]");
      if (!btn || state.replayMode) return;
      const rec = state.optimization.recommendations[Number(btn.dataset.commitIdx)];
      if (!rec) return;
      btn.disabled = true;
      try {
        const res = await apiJson("/api/decisions", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({
            quoteId: rec.quoteId,
            orderQuantity: rec.orderQuantity,
            affectedOrderExposureProxyUSD: rec.affectedOrderExposureProxyUSD,
          }),
        });
        toast(`Committed ${res.decisionId} & logged SCO Issue ${res.linkedIssueId}`);
        await loadAllLive();
      } catch (e) {
        toast("Commit failed: " + e.message);
        btn.disabled = false;
      }
    });

    $("btn-weather-live").addEventListener("click", async () => {
      if (state.replayMode) return toast("Live weather write disabled in read-only snapshot mode.");
      try {
        const res = await apiJson("/api/weather/refresh?threshold=75&simulateSpike=0", { method: "POST" });
        toast(`Ingested ${res.readingsStored}h (${res.source}), peak ${res.peakHumidityPct}% RH`);
        await loadAllLive();
      } catch (e) {
        toast(e.message);
      }
    });

    $("btn-weather-spike").addEventListener("click", async () => {
      if (state.replayMode) return toast("Storm spike write disabled in read-only snapshot mode.");
      try {
        const res = await apiJson("/api/weather/refresh?threshold=75&simulateSpike=1", { method: "POST" });
        toast(`Storm spike ingested: ${res.highRiskHours}h >= 75% RH, SCO Issue ${res.issueUid}`);
        await loadAllLive();
      } catch (e) {
        toast(e.message);
      }
    });

    $("btn-demo-quote").addEventListener("click", async () => {
      if (state.replayMode) return toast("Transient quote creation disabled in read-only snapshot mode.");
      try {
        const res = await apiJson("/api/transient/demo-quote?rule=15s", { method: "POST" });
        toast(`Created transient quote ${res.quoteId} (rule ${res.transientRule}, expires ${res.expiresAtUTC})`);
        await loadAllLive();
      } catch (e) {
        toast(e.message);
      }
    });

    $("btn-purge-now").addEventListener("click", async () => {
      if (state.replayMode) return toast("Transient purge disabled in read-only snapshot mode.");
      try {
        const res = await apiJson("/api/transient/purge", { method: "POST" });
        toast(`DPI-I-393 PurgeExpired() deleted ${res.totalDeleted} expired row(s).`);
        await loadAllLive();
      } catch (e) {
        toast(e.message);
      }
    });

    // Try Live SCO API first; fall back to Read-Only Snapshot Replay (snapshot.json) if hosted statically
    try {
      await loadAllLive();
    } catch (_) {
      try {
        const snap = await apiJson("snapshot.json");
        state.replayMode = true;
        state.snapshot = snap;
        state.overview = snap.overview;
        state.scoKpis = snap.scoKpis;
        state.transient = snap.transient;
        const banner = $("mode-banner");
        banner.innerHTML =
          `<strong>Interactive Read-Only Monday Snapshot Demo</strong> — Exported from live InterSystems SCO CE 2026.1-1.7.3 (${esc(snap.exportedAtUTC)}). ` +
          `Optimizer sliders, FEFO lot queries, KPIs, and tables are live-interactive; write actions (Log Decision, Weather Poll, Transient Purge) require local Docker Compose.`;
        banner.classList.remove("hidden");
        $("sco-status-pill").textContent = "Read-Only SCO Snapshot Replay";
        ["btn-weather-live", "btn-weather-spike", "btn-demo-quote", "btn-purge-now"].forEach(
          (id) => ($(id).disabled = true)
        );
        renderOverview();
        renderScoKpis();
        renderTransient();
        await runOptimization();
        await runFefoQuery();
      } catch (err) {
        toast("Unable to reach live SCO API or snapshot.json: " + err.message);
      }
    }
  }

  document.addEventListener("DOMContentLoaded", init);
})();
