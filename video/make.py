"""Generate ss/index.html: Second-Source demo video (HyperFrames composition, captions, no voice)."""
import html, json, pathlib, sys

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "./ss")
HERE = pathlib.Path(__file__).resolve().parent
OUT = ROOT / "index.html"
opt = json.load(open(ROOT / "ss-opt.json"))
s = opt["summary"]

scenes, captions, anim = [], [], []
def scene(sid, start, dur, inner): scenes.append((sid, start, dur, inner))
def cap(start, dur, text): captions.append((start, dur, text))

t = 0
scene("s-title", t, 8, """
<div class="title-wrap">
  <div data-layout-ignore class="eyebrow">InterSystems Programming Contest · Holiday Rush Supply Chain</div>
  <h1 id="t-h1">Second-Source</h1>
  <p id="t-sub">Emergency backup buying for Sam's Monday on Supply Chain Orchestrator</p>
  <div class="chips" id="t-chips"><span>SCO 2026.1</span><span>Embedded Python optimizer</span><span>Ideas Portal DPI-I-393</span><span>IPM</span></div>
</div>""")
anim += [f"tl.from('#t-h1',{{scale:0.96,duration:1.2,ease:'power3.out'}},{t});",
         f"tl.from('#t-chips span',{{opacity:0,y:16,duration:0.4,stagger:0.15}},{t+1.6});"]
t += 8

scene("s-question", t, 13, """
<div class="q-wrap">
  <div data-layout-ignore class="eyebrow">Snapshot 11 December 2026 · CrunchCo Distribution, Harrisburg</div>
  <h2 id="q-h">The usual suppliers are late and baskets are short.<br/>Who should Sam buy from, and is it worth it?</h2>
  <div class="problems">
    <div class="prob" id="p1"><b>1,090 units short</b><span>candy canes, gingerbread cookies, dark chocolate Santas</span></div>
    <div class="prob" id="p2"><b>Two suppliers below 70%</b><span>Golden Oven Bakery and Prairie Crunch Snacks</span></div>
    <div class="prob" id="p3"><b>A damp afternoon</b><span>7 hours at 75% humidity or more</span></div>
  </div>
</div>""")
cap(t+1, 6, "Sam runs the CrunchCo warehouse. Two primary suppliers are delivering late in the holiday rush.")
cap(t+7, 6, "Second-Source finds backup suppliers that close the gap inside a budget and a deadline.")
anim += [f"tl.from('#q-h',{{opacity:0,y:30,duration:0.7}},{t+0.3});",
         f"tl.from('.prob',{{opacity:0,y:30,duration:0.5,stagger:0.35}},{t+1.6});"]
t += 13

scene("s-console", t, 22, """
<div class="frame big light" id="cs-frame"><div class="bar"><i></i><i></i><i></i><span data-layout-ignore>Second-Source console · live on SCO CE, namespace SC</span></div>
<div class="shot" data-layout-allow-overflow><img src="assets/ss-top.png"/></div>
<div class="hl" id="cs-hl1" style="left:243px;top:126px;width:1131px;height:126px"></div>
<div class="hl" id="cs-hl2" style="left:243px;top:309px;width:1131px;height:342px"></div>
</div>""")
cap(t+0.5, 7, "One command installs the app on the SCO Community image and loads the official CrunchCo snapshot.")
cap(t+7.5, 7, "Six numbers frame the morning: supplier on-time, expiring stock, late orders, revenue, humidity, coverage.")
cap(t+14.5, 7.5, "The optimizer runs first: an $8,000 emergency budget and new quotes that land within 48 hours.")
anim += [f"tl.from('#cs-frame',{{opacity:0,scale:0.96,duration:0.8}},{t});",
         f"tl.fromTo('#cs-hl1',{{opacity:0}},{{opacity:1,duration:0.4}},{t+7.5});",
         f"tl.to('#cs-hl1',{{opacity:0,duration:0.4}},{t+14.2});",
         f"tl.fromTo('#cs-hl2',{{opacity:0}},{{opacity:1,duration:0.4}},{t+14.5});",
         f"tl.to('#cs-hl2',{{opacity:0,duration:0.4}},{t+21.5});"]
t += 22

money = lambda v: f"${v:,.2f}"
scene("s-opt", t, 30, f"""
<div class="frame panelf" id="op-frame" data-layout-allow-overflow><img src="assets/ss-panel-optimizer.png" id="op-img"/></div>
<div class="callouts">
  <div class="co hot" id="oc1"><span>Shortfall covered</span><b>{s['acuteShortfallCoveredUnits']:,} of {s['acuteShortfallUnits']:,}</b></div>
  <div class="co" id="oc2"><span>Backup orders</span><b>{s['recommendationsCount']} split orders</b></div>
  <div class="co" id="oc3"><span>Proposed spend</span><b>{money(s['totalEmergencySpendUSD'])}</b></div>
  <div class="co" id="oc4"><span>Premium over usual price</span><b>+{money(s['emergencyPremiumUSD'])}</b></div>
</div>""")
cap(t+0.5, 9, "It ranks 24 spot quotes from Second-Source's own dataset by landed cost, reliability and lead time.")
cap(t+9.5, 10, "Every short unit is covered with six split orders for $6,487.10, leaving $1,512.90 of the budget.")
cap(t+19.5, 10.5, "Sam sees each vendor, the rush freight and the premium over the usual price before logging a decision.")
anim += [f"tl.from('#op-frame',{{opacity:0,y:30,duration:0.7}},{t});",
         f"tl.from('.callouts .co',{{opacity:0,x:40,duration:0.5,stagger:0.5}},{t+2});",
         f"tl.fromTo('#op-img',{{y:0}},{{y:-(1249*1260/1332-752),duration:24,ease:'power1.inOut'}},{t+3});"]
t += 30

tight = "→ 3 orders · $3,997.25 · 895 of 1,090 units (82.1%)"
scene("s-python", t, 20, f"""
<div class="term" id="py-term">
  <div class="bar"><i></i><i></i><i></i><span data-layout-ignore>terminal</span></div>
  <pre><span class="pr">$</span> GET /api/optimize?budget=8000&amp;maxLeadHours=48
<span class="ok">→ {s['recommendationsCount']} orders · {money(s['totalEmergencySpendUSD'])} · {s['acuteShortfallCoveredUnits']:,} of {s['acuteShortfallUnits']:,} units (100%)</span>

<span class="pr">$</span> GET /api/optimize?budget=4000&amp;maxLeadHours=24
<span class="ok">{html.escape(tight)}</span>

<span class="dim">SecondSource.Engine.Optimizer · [ Language = python ] · runs inside IRIS</span></pre>
</div>
<div class="tag" id="py-tag">Change the budget or the deadline and the plan is recalculated in IRIS</div>""")
cap(t+0.5, 9.5, "The optimizer is Embedded Python inside IRIS, working on SCO's own data.")
cap(t+10, 10, "With half the budget and a 24-hour deadline, it covers 82% of the gap and says so.")
anim += [f"tl.from('#py-term',{{opacity:0,y:30,duration:0.6}},{t});",
         f"tl.from('#py-tag',{{opacity:0,y:20,duration:0.5}},{t+3});"]
t += 20

scene("s-sup", t, 22, """
<div class="stack">
  <div class="frame panelw" id="su-frame"><img src="assets/ss-panel-suppliers.png"/></div>
  <div class="frame panelw" id="fe-frame"><img src="assets/ss-panel-fefo.png"/></div>
</div>""")
cap(t+0.5, 10.5, "Supplier on-time comes from a DeepSee cube and SCO Business KPIs: Golden Oven Bakery is at 60.1%.")
cap(t+11, 11, "The FEFO lot API returns the next lot that can still ship, skipping expired lots and anything within 21 days.")
anim += [f"tl.from('#su-frame',{{opacity:0,y:30,duration:0.6}},{t});",
         f"tl.from('#fe-frame',{{opacity:0,y:30,duration:0.6}},{t+10.5});"]
t += 22

scene("s-hum", t, 20, """
<div class="frame panelw solo" id="hu-frame"><img src="assets/ss-panel-humidity.png"/></div>""")
cap(t+0.5, 10, "A weather service in SCO's own production loads the hourly humidity forecast for the warehouse.")
cap(t+10.5, 9.5, "Seven hours at 75% or more open a HumidityAlert issue in SCO Issue Management.")
anim += [f"tl.from('#hu-frame',{{opacity:0,y:30,duration:0.6}},{t});"]
t += 20

scene("s-ttl", t, 20, """
<div class="frame panelw solo" id="tt-frame"><img src="assets/ss-panel-transient.png"/></div>""")
cap(t+0.5, 10, "Spot quotes go stale, so Second-Source implements Ideas Portal DPI-I-393: transient data with a time to live.")
cap(t+10.5, 9.5, "Each quote carries its own TTL rule, and a scheduled IRIS task purges expired rows every 15 minutes.")
anim += [f"tl.from('#tt-frame',{{opacity:0,y:30,duration:0.6}},{t});"]
t += 20

scene("s-dash", t, 22, """
<div class="frame big" id="db-frame"><div class="bar"><i></i><i></i><i></i><span data-layout-ignore>SCO user portal · SecondSource/Monday Sourcing</span></div>
<div class="shot" data-layout-allow-overflow><img src="assets/ss-sco-dashboard.png" style="height:816px;width:auto;margin:0 auto"/></div>
</div>""")
cap(t+0.5, 10.5, "Inside SCO itself, a native dashboard shows the same plan next to supplier deliveries and open risk.")
cap(t+11, 11, "Inventory by expiry, late store orders, humidity hours and revenue by gift basket complete Sam's view.")
anim += [f"tl.from('#db-frame',{{opacity:0,scale:0.96,duration:0.8}},{t});"]
t += 22

scene("s-close", t, 14, """
<div class="title-wrap">
  <div data-layout-ignore class="eyebrow">Built on the official contest data</div>
  <h2 id="c-h">python3 install.py</h2>
  <div class="bonus" id="c-b">
    <span>All 4 contest tasks</span><span>Embedded Python</span><span>Own dataset</span><span>IPM module</span><span>Docker</span><span>DPI-I-393</span>
  </div>
  <p id="c-url">github.com/himanshu748/Second-Source</p>
</div>""")
cap(t+0.5, 6.5, "One command from a clean clone. Every number here comes from the official CrunchCo snapshot.")
cap(t+7, 7, "Second-Source: who to buy from when the usual supplier is late.")
anim += [f"tl.from('#c-h',{{opacity:0,y:30,duration:0.7}},{t+0.3});",
         f"tl.from('#c-b span',{{opacity:0,y:16,duration:0.4,stagger:0.2}},{t+1.2});",
         f"tl.from('#c-url',{{opacity:0,duration:0.6}},{t+3});"]
t += 14
TOTAL = t

for sid, start, dur, _ in scenes:
    anim.append(f"tl.set('#{sid}',{{opacity:1}},0);" if start == 0 else f"tl.fromTo('#{sid}',{{opacity:0}},{{opacity:1,duration:0.5}},{start});")
    anim.append(f"tl.to('#{sid}',{{opacity:0,duration:0.5}},{start+dur-0.5});")
for i, (start, dur, _) in enumerate(captions):
    anim.append(f"tl.fromTo('#cap{i}',{{opacity:0,y:12}},{{opacity:1,y:0,duration:0.35}},{start});")
    anim.append(f"tl.to('#cap{i}',{{opacity:0,duration:0.3}},{start+dur-0.3});")
anim.append(f"tl.fromTo('#progress',{{scaleX:0}},{{scaleX:1,duration:{TOTAL},ease:'none'}},0);")

css = (HERE / "style.css").read_text() + (HERE / "extra.css").read_text()
scene_html = "\n".join(f'<section id="{sid}" class="clip scene" data-start="{st}" data-duration="{d}" data-track-index="0">{inner}</section>' for sid, st, d, inner in scenes)
cap_html = "\n".join(f'<div id="cap{i}" class="clip caption" data-start="{st}" data-duration="{d}" data-track-index="1">{html.escape(txt)}</div>' for i, (st, d, txt) in enumerate(captions))
OUT.write_text(f"""<!doctype html>
<html lang="en">
<head>
<meta charset="UTF-8" />
<meta name="viewport" content="width=1920, height=1080" />
<script src="assets/gsap.min.js"></script>
<style>{css}</style>
</head>
<body>
<div id="root" data-composition-id="main" data-start="0" data-duration="{TOTAL}" data-width="1920" data-height="1080">
<div class="bg"></div>
{scene_html}
{cap_html}
<div id="progress"></div>
</div>
<script>
const tl = gsap.timeline({{ paused: true }});
{chr(10).join(anim)}
window.__timelines = window.__timelines || {{}};
window.__timelines["main"] = tl;
tl.seek(0);
</script>
</body>
</html>
""")
print("total seconds", TOTAL, "captions", len(captions))
