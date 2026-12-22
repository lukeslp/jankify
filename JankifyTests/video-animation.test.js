"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const test = require("node:test");
const vm = require("node:vm");
const { extractFunction, loadFunctions } = require("./helpers/load-functions.js");

const video = loadFunctions(["fileLooksLikeVideo"]);
const html = fs.readFileSync("index.html", "utf8");

test("recognizes browser-decodable video MIME types and extensions", () => {
  assert.equal(video.fileLooksLikeVideo({ type: "video/mp4", name: "clip" }), true);
  assert.equal(video.fileLooksLikeVideo({ type: "", name: "clip.MOV" }), true);
  assert.equal(video.fileLooksLikeVideo({ type: "", name: "clip.webm" }), true);
  assert.equal(video.fileLooksLikeVideo({ type: "application/pdf", name: "clip.pdf" }), false);
});

test("animation UI exposes GIF, sprite-sheet, and video exports", () => {
  assert.match(html, /id="make-gif"/);
  assert.match(html, /id="make-sheet"/);
  assert.match(html, /id="make-video"/);
  assert.match(html, /accept="image\/\*,video\/\*/);
});

test("video sampling remains bounded", () => {
  assert.match(html, /MAX_VIDEO_SECONDS:\s*10/);
  assert.match(html, /MAX_FRAMES:\s*300/);
  assert.match(html, /id="animation-fps"[^>]+max="30"/);
});

test("animation preflight bounds rendered pixels, source frames and padded sheets", () => {
  const anim = loadFunctions(["pixelDimensions", "animationLayout"]);
  anim.ANIM = { MAX_FRAME_BYTES: 256 * 1024 * 1024 };
  const values = { "pixel-grid": 128, "pixel-display": 16, "sheet-columns": 6 };
  const job = { kind: "gif", state: { mode: "pixel" }, $: id => ({ value: values[id] }) };
  assert.throws(() => anim.animationLayout(job, 640, 640, 72), /memory budget/);
  values["pixel-grid"] = 64;
  values["pixel-display"] = 8;
  const layout = anim.animationLayout(job, 640, 320, 72);
  assert.equal(layout.width, 512);
  assert.equal(layout.height, 256);
  assert.throws(() => anim.animationLayout(job, 640, 640, 300), /memory budget/);
  job.kind = "sheet";
  values["sheet-columns"] = 1;
  assert.throws(() => anim.animationLayout(job, 640, 640, 72), /memory budget/);
  job.state.mode = "emoji";
  values["emoji-window"] = 1;
  values["emoji-scale"] = 40;
  assert.throws(() => anim.animationLayout(job, 640, 640, 1), /memory budget/);
  assert.throws(() => anim.animationLayout(job, 240, 2, 2), /memory budget/);
  for (job.kind of ["gif", "video"]) {
    assert.equal(anim.animationLayout(job, 240, 2, 2).width, 9600);
  }
});

function samplingContext(clip) {
  const anim = loadFunctions(["animationLayout", "videoFrameDimensions", "videoFrameCanvas", "waitForMedia"]);
  Object.assign(anim, {
    ANIM: { MAX_FRAME_BYTES: 4096, MAX_DIM: 640, MAX_VIDEO_SECONDS: 10 },
    animState: { active: true },
    URL: { createObjectURL: () => "blob:clip", revokeObjectURL: url => { anim.revoked = url; } },
    document: { createElement: tag => tag === "video" ? clip : {
      getContext: () => ({
        drawImage() {},
        getImageData: (x, y, width, height) => ({ width, height, data: new Uint8ClampedArray(width * height * 4) }),
      }),
    } },
    nextFrame() {}, showLoading() {},
  });
  for (const name of ["openVideoFile", "seekVideo", "framesFromVideo"]) {
    vm.runInContext("async " + extractFunction(html, name), anim);
  }
  return anim;
}

const videoJob = { kind: "gif", state: { mode: "rough" }, seconds: 1, fps: 2, maxFrames: 2 };

test("video sampling retains the preflight size across resolution changes", async () => {
  const clip = { videoWidth: 8, videoHeight: 4, duration: 1, readyState: 2 };
  const anim = samplingContext(clip);
  anim.seekVideo = (video, time) => {
    if (time) video.videoWidth = video.videoHeight = 640;
  };
  const { frames } = await anim.framesFromVideo({}, videoJob);
  assert.equal(frames.length, 2);
  assert.ok(frames.every(f => f.width === 8 && f.height === 4 && f.data.length === 128));
  assert.equal(anim.revoked, "blob:clip");
});

test("cancelling metadata, data and seek waits removes listeners and revokes the URL", async () => {
  for (const [readyState, event] of ["loadedmetadata", "loadeddata", "seeked"].entries()) {
    const listeners = new Map();
    const clip = {
      readyState, videoWidth: 8, videoHeight: 4, duration: 1, currentTime: 0.5,
      addEventListener(type, handler) { listeners.set(type, handler); },
      removeEventListener(type, handler) {
        if (listeners.get(type) === handler) listeners.delete(type);
      },
    };
    const anim = samplingContext(clip);
    const pending = anim.framesFromVideo({}, videoJob);
    await new Promise(resolve => setImmediate(resolve));
    assert.ok(listeners.has(event));
    anim.animState.abort = true;
    anim.animState.wake();
    await assert.rejects(pending, /aborted/);
    assert.equal(listeners.size, 0);
    assert.equal(anim.animState.wake, null);
    assert.equal(anim.revoked, "blob:clip");
  }
});

test("a busy import retains the latest selection until cleanup", async () => {
  const opened = [];
  let release;
  const anim = {
    animState: {}, updateAnimAvailability() {},
    importFile(file) {
      opened.push(file);
      if (file === "first") return new Promise(resolve => { release = resolve; });
    },
  };
  vm.runInNewContext("async " + extractFunction(html, "handleIncomingFile"), anim);
  const pending = anim.handleIncomingFile("first");
  await anim.handleIncomingFile("second");
  await anim.handleIncomingFile("latest");
  assert.deepEqual(opened, ["first"]);
  release();
  await pending;
  assert.deepEqual(opened, ["first", "latest"]);
  assert.equal(anim.animState.importing, false);
});

test("animation job snapshots source and controls and locks out overlapping exports", async () => {
  const anim = loadFunctions(["animationJob"]);
  const grid = { id: "pixel-grid", value: "64" };
  const source = { kind: "gif", file: {} };
  const control = { inert: false };
  let release;
  Object.assign(anim, {
    state: { mode: "pixel", seed: 7, sourceAnimation: source },
    ANIM: { MAX_FRAMES: 300 },
    document: {
      querySelectorAll: selector => selector.includes("input[id]") ? [grid] : [control],
      querySelector: () => ({ value: "mono" }),
    },
    $: () => ({ value: "6" }),
    animState: {}, reducedMotion: null, updateAnimAvailability() {}, showLoading() {},
    gifWarningGate: () => new Promise(resolve => { release = resolve; }),
  });
  vm.runInContext("async " + extractFunction(html, "exportAnimation"), anim);
  const job = anim.animationJob("gif");
  const pending = anim.exportAnimation("gif");
  const firstGate = release;
  grid.value = "128";
  anim.state.mode = "ascii";
  anim.state.sourceAnimation = { kind: "video" };
  assert.equal(job.$("pixel-grid").value, "64");
  assert.equal(job.state.mode, "pixel");
  assert.equal(job.source, source);
  assert.equal(control.inert, true);
  const second = anim.exportAnimation("video");
  assert.equal(release, firstGate);
  release(null);
  await Promise.all([pending, second]);
  assert.equal(anim.animState.active, false);
  assert.equal(control.inert, false);
});

test("export captures its own canvas and slows alternating regions at source speed", async () => {
  const anim = loadFunctions(["animationLayout", "clampDelays", "wholeFrameFlashes", "analyzeFlash"]);
  const preview = { mode: "ascii", width: 100 };
  const canvas = { getContext: () => ({ getImageData: () => canvas.image }) };
  Object.assign(anim, {
    state: preview, animState: {}, ANIM: { MODES: ["rough"], MAX_FRAME_BYTES: 1024, DELAY_FLOOR_SAFE_MS: 167 },
    document: { createElement: () => canvas },
    ImageData: class { constructor(data) { this.data = data; } },
    nextFrame() {}, showLoading() {},
    runMode(mode, render) {
      assert.equal(mode, "rough");
      render.ensureCanvas(2, 1).image = render.state.imageData;
    },
  });
  vm.runInContext("async " + extractFunction(html, "runAnimatedPipeline"), anim);
  const frames = [0, 255].map(v => ({
    width: 2, height: 1, delayMs: 40,
    data: Uint8ClampedArray.of(v, v, v, 255, 255 - v, 255 - v, 255 - v, 255),
  }));
  const result = await anim.runAnimatedPipeline({ width: 2, height: 1, frames },
    { kind: "video", state: { mode: "rough" } }, 0);
  assert.ok(result.frames.every(f => f.delayMs >= 167));
  assert.ok(frames.every(f => f.data === null));
  assert.equal(canvas.width, 0);
  assert.deepEqual(preview, { mode: "ascii", width: 100 });
});
