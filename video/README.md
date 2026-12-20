# Demo video source

The demo video (`docs/second-source-demo.mp4`, 3:11) is a [HyperFrames](https://hyperframes.heygen.com) composition built from real screens of a fresh Second-Source install.

1. Install Second-Source (`python3 install.py`) and leave it running.
2. In a HyperFrames project (`npx hyperframes init ss --example blank`), copy `gsap.min.js` from the `gsap` npm package into `ss/assets/`.
3. Capture the screens: `node shots.mjs <chrome> ss/assets <app URL>` (Chrome from `npx hyperframes browser path`). Copy `docs/sco-dashboard.png` to `ss/assets/ss-sco-dashboard.png` and crop `ss-panel-transient.png` to 1332x690 from the top left.
4. Save the default plan as `ss/ss-opt.json`: `curl '<app URL>/api/optimize?budget=8000&maxLeadHours=48&requireMoistureSafe=false' > ss/ss-opt.json`.
5. `python3 make.py ss` writes `ss/index.html`; then `npx hyperframes render`.

The video has captions and no voice track, so a narration can be laid over it.
