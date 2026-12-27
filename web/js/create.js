const Create = {
  previewVersion: 0,
  previewController: null,
  previewAudio: null,
  previewUrl: null,
  previewCleanup: null,

  render() {
    this.stopPreview({ resetButton: false });
    const el = document.getElementById("tab-create");
    const opt = v => `<option value="${T2A.esc(v.id)}" ${v.id === T2A.state.voice ? "selected" : ""}>${T2A.esc(v.label)}${v.kind === "cloned" ? " (cloned)" : ` · ${T2A.esc(v.accent)} ${T2A.esc(v.gender)}`}</option>`;
    const group = (label, kind) => {
      const o = T2A.state.voices.filter(v => v.kind === kind).map(opt).join("");
      return o ? `<optgroup label="${label}">${o}</optgroup>` : "";
    };
    const voiceOpts = group("Studio voice (best quality, needs a graphics card)", "studio")
      + group("Fast voices (Kokoro, any PC)", "preset") + group("Your voices", "cloned");
    el.innerHTML = `
      <h2>Create audiobook</h2>
      <p class="subtitle">Drop in manuscripts (.txt, Markdown, DOCX, EPUB or PDF), set options, and generate.</p>
      ${Onboarding.markup()}
      <div class="grid2">
        <div class="panel">
          <div class="label">Source files</div>
          <div class="dropzone" id="dz" role="button" tabindex="0" aria-label="Add manuscript files: press Enter to browse, or drop files here">Drop manuscript files here, or click to browse
            <input type="file" id="fi" multiple accept=".md,.txt,.docx,.epub,.pdf" aria-label="Manuscript files" hidden></div>
          <button class="btn example" id="use-example" type="button">Use safe example</button>
          <p id="example-status" class="muted" role="status"></p>
          <div class="filelist" id="fl"></div>
        </div>
        <div class="panel">
          <div class="label">Settings</div>
          <div class="field"><label for="f-title">Title</label><input id="f-title" placeholder="My Book" value="${T2A.esc(this.savedSetting("title"))}"></div>
          <div class="field"><label for="f-author">Author</label><input id="f-author" placeholder="Author name" value="${T2A.esc(this.savedSetting("author"))}"></div>
          <div class="field"><label for="f-cover">Cover artwork (optional)</label><input id="f-cover" type="file" accept="image/jpeg,image/png,image/webp"></div>
          <div class="field"><label for="f-voice">Narrator voice</label>
            <div class="voicepick"><select id="f-voice">${voiceOpts}</select>
              <button class="btn" id="f-prev" type="button" aria-label="Preview narrator voice">▶ Preview</button></div></div>
          <div class="field"><label for="f-speed">Speed · <span id="spd">${T2A.state.speed}</span>×</label>
            <input type="range" id="f-speed" min="0.5" max="1.5" step="0.05" value="${T2A.state.speed}"></div>
          <button class="btn primary" id="gen" disabled>Generate Audiobook</button>
          <div class="progress" id="prog" ${T2A.state.activeJob ? "" : "hidden"}>
            <div class="bar" role="progressbar" aria-label="Audiobook render progress" aria-valuemin="0" aria-valuemax="100" aria-valuenow="${T2A.state.renderProgress.percent}"><div class="barf" id="barf" style="width:${T2A.state.renderProgress.percent}%"></div></div>
            <div class="meta" role="status" aria-live="polite"><span id="pmsg">${T2A.esc(T2A.state.renderProgress.message)}</span><span id="ppct">${T2A.state.renderProgress.percent}%</span></div>
            <button class="btn" id="cancel-render" type="button">Cancel render</button>
          </div>
        </div>
      </div>
      <div class="panel" style="margin-top:20px">
        <div class="label">Detected chapters <span id="chcount" class="muted"></span></div>
        <div class="chaplist" id="chaps"><span class="muted">Add files to see chapters.</span></div>
        <details id="book-editor" style="margin-top:14px">
          <summary>Edit prepared manuscript and chapter markers</summary>
          <label for="book-text" class="muted">Use lines beginning with ## to define chapter titles.</label>
          <textarea id="book-text" rows="14" style="width:100%;margin-top:8px" spellcheck="true">${T2A.esc(T2A.state.bookText)}</textarea>
          <button class="btn" id="apply-text" type="button" style="margin-top:8px">Apply manuscript edits</button>
        </details>
      </div>`;
    this.bind();
    Onboarding.bind();
    this.refreshVoices();
  },

  // Rebuild the narrator list from the latest health/voices; blocked voices are disabled with a plain reason.
  refreshVoices() {
    const sel = document.getElementById("f-voice");
    if (!sel || !T2A.state.voices.length) return;
    const h = T2A.state.health;
    const unavailable = h && h.studio && !h.studio.available ? h.studio.reason : "";
    const prevVoice = T2A.state.voice;
    const cur = T2A.state.voices.find(v => v.id === T2A.state.voice);
    if ((!cur || T2A.voiceBlocked(cur)) && h && T2A.state.voices.some(v => v.id === h.defaultVoice)) T2A.state.voice = h.defaultVoice;
    if (T2A.state.voice !== prevVoice) this.stopPreview();
    const opt = v => {
      const blocked = T2A.voiceBlocked(v);
      const label = T2A.esc(v.label) + (blocked ? " (unavailable)" : v.kind === "cloned" ? " (cloned)" : " · " + T2A.esc(v.accent) + " " + T2A.esc(v.gender));
      return '<option value="' + T2A.esc(v.id) + '"' + (v.id === T2A.state.voice ? " selected" : "") + (blocked ? " disabled" : "") + ">" + label + "</option>";
    };
    const group = (label, kind) => {
      const o = T2A.state.voices.filter(v => v.kind === kind).map(opt).join("");
      return o ? '<optgroup label="' + label + '">' + o + "</optgroup>" : "";
    };
    sel.innerHTML = group("Studio voice (best quality, needs a graphics card)", "studio")
      + group("Fast voices (Kokoro, any PC)", "preset") + group("Your voices", "cloned");
    sel.value = T2A.state.voice;
    let note = document.getElementById("voice-note");
    if (!note) {
      note = document.createElement("div");
      note.id = "voice-note"; note.className = "muted"; note.setAttribute("role", "status");
      sel.closest(".field").appendChild(note);
    }
    note.textContent = unavailable ? "Studio voice and cloning are unavailable: " + unavailable : "";
  },

  savedSetting(name) {
    try { return JSON.parse(localStorage.getItem("text2audio.settings") || "{}")[name] || ""; }
    catch { return ""; }
  },

  saveSettings() {
    const settings = {
      title: document.getElementById("f-title")?.value || "",
      author: document.getElementById("f-author")?.value || "",
      voice: T2A.state.voice,
      speed: T2A.state.speed,
    };
    localStorage.setItem("text2audio.settings", JSON.stringify(settings));
  },

  bind() {
    const dz = document.getElementById("dz"), fi = document.getElementById("fi");
    dz.onclick = () => fi.click();
    dz.onkeydown = e => { if (e.key === "Enter" || e.key === " ") { e.preventDefault(); fi.click(); } };
    fi.onchange = () => this.addFiles([...fi.files]);
    dz.ondragover = e => { e.preventDefault(); dz.classList.add("drag"); };
    dz.ondragleave = () => dz.classList.remove("drag");
    dz.ondrop = e => { e.preventDefault(); dz.classList.remove("drag"); this.addFiles([...e.dataTransfer.files]); };
    document.getElementById("use-example").onclick = () => this.loadExample();
    document.getElementById("f-voice").onchange = e => {
      T2A.state.voice = e.target.value;
      this.stopPreview();
      this.saveSettings();
    };
    document.getElementById("f-speed").oninput = e => {
      T2A.state.speed = parseFloat(e.target.value); document.getElementById("spd").textContent = e.target.value; this.saveSettings(); };
    for (const id of ["f-title", "f-author"]) {
      document.getElementById(id).oninput = () => {
        this.invalidateExample();
        this.saveSettings();
      };
    }
    document.getElementById("book-text").oninput = () => this.invalidateExample();
    document.getElementById("f-prev").onclick = () => this.preview();
    document.getElementById("gen").onclick = () => this.generate();
    document.getElementById("apply-text").onclick = () => this.applyEditedText();
    document.getElementById("cancel-render").onclick = () => this.cancelRender();
    this.renderFiles();
  },

  invalidateExample() {
    const request = this.exampleRequest;
    if (!request || request.button !== document.getElementById("use-example")) return;
    request.valid = false;
    document.getElementById("example-status").textContent =
      "Your draft is still here. Use the example from an empty draft.";
  },

  async loadExample() {
    const button = document.getElementById("use-example");
    if (this.exampleRequest?.button === button) return;
    const status = document.getElementById("example-status");
    const title = document.getElementById("f-title");
    const author = document.getElementById("f-author");
    const editor = document.getElementById("book-text");
    const hasDraft = () => T2A.state.files.length || T2A.state.bookText ||
      title.value || author.value || editor.value;
    if (hasDraft()) {
      status.textContent = "Your draft is still here. Use the example from an empty draft.";
      return;
    }

    const request = { button, valid: true };
    const ownsChooser = () => request.valid && this.exampleRequest === request &&
      button === document.getElementById("use-example") && !document.getElementById("tab-create").hidden && !hasDraft();
    this.exampleRequest = request;
    button.setAttribute("aria-disabled", "true");
    button.textContent = "Loading example…";
    status.textContent = "Loading example…";
    try {
      const response = await fetch("/examples/sample-book.txt");
      if (!response.ok) throw new Error("Example unavailable");
      const content = await response.text();
      if (!ownsChooser()) return;
      const file = new File([content], "safe-example-book.txt", { type: "text/plain" });
      this.addFiles([file], { example: true });
      title.value = "A Quiet Village";
      author.value = "Synthetic Example";
      this.saveSettings();
      Onboarding.advanceTo(1);
      status.textContent = "Example file added.";
    } catch {
      if (ownsChooser()) status.textContent = "Couldn’t load the example. Try again or choose a manuscript.";
    } finally {
      if (this.exampleRequest === request) this.exampleRequest = null;
      button.setAttribute("aria-disabled", "false");
      button.textContent = "Use safe example";
    }
  },

  addFiles(fileList, { example = false } = {}) {
    const wanted = fileList.filter(f => /\.(md|txt|docx|epub|pdf)$/i.test(f.name));
    if (wanted.length && !example) this.invalidateExample();
    T2A.state.files.push(...wanted);
    T2A.state.bookText = ""; T2A.state.ingestReady = false;
    T2A.state.files.sort((a, b) => a.name.localeCompare(b.name, undefined, { numeric: true }));
    this.renderFiles(); this.refreshChapters();
  },

  renderFiles() {
    const fl = document.getElementById("fl");
    fl.innerHTML = T2A.state.files.map((f, i) =>
      `<div class="filerow" draggable="true" data-i="${i}">
         <span class="grip">⋮⋮</span><span class="nm">${T2A.esc(f.name)}</span>
         <span class="wc">${Math.round(f.size / 6)}w</span>
         <button class="x up" data-i="${i}" aria-label="Move ${T2A.esc(f.name)} up">↑</button>
         <button class="x down" data-i="${i}" aria-label="Move ${T2A.esc(f.name)} down">↓</button>
         <button class="x remove" data-x="${i}" aria-label="Remove ${T2A.esc(f.name)}">✕</button></div>`).join("");
    fl.querySelectorAll(".remove").forEach(b => b.onclick = () => {
      this.invalidateExample();
      T2A.state.files.splice(+b.dataset.x, 1); T2A.state.bookText = "";
      T2A.state.ingestReady = false; this.renderFiles(); this.refreshChapters(); });
    fl.querySelectorAll(".up,.down").forEach(b => b.onclick = () => {
      const from = +b.dataset.i, to = from + (b.classList.contains("up") ? -1 : 1);
      if (to < 0 || to >= T2A.state.files.length) return;
      this.invalidateExample();
      const [file] = T2A.state.files.splice(from, 1); T2A.state.files.splice(to, 0, file);
      T2A.state.bookText = ""; T2A.state.ingestReady = false;
      this.renderFiles(); this.refreshChapters();
    });
    this.enableReorder(fl);
    document.getElementById("gen").disabled = Boolean(T2A.state.activeJob) ||
      !T2A.state.files.length || !T2A.state.ingestReady;
  },

  enableReorder(fl) {
    let dragI = null;
    fl.querySelectorAll(".filerow").forEach(row => {
      row.ondragstart = () => { dragI = +row.dataset.i; row.classList.add("dragging"); };
      row.ondragend = () => row.classList.remove("dragging");
      row.ondragover = e => e.preventDefault();
      row.ondrop = e => {
        e.preventDefault(); const dropI = +row.dataset.i;
        if (dragI === null || dragI === dropI) return;
        this.invalidateExample();
        const arr = T2A.state.files; const [m] = arr.splice(dragI, 1); arr.splice(dropI, 0, m);
        T2A.state.bookText = ""; T2A.state.ingestReady = false;
        this.renderFiles(); this.refreshChapters();
      };
    });
  },

  async refreshChapters() {
    const version = ++T2A.state.ingestVersion;
    const chaps = document.getElementById("chaps");
    if (!T2A.state.files.length) { chaps.innerHTML = `<span class="muted">Add files to see chapters.</span>`;
      T2A.state.bookText = ""; T2A.state.ingestReady = false; T2A.state.chapters = [];
      document.getElementById("chcount").textContent = ""; return false; }
    T2A.state.ingestReady = false;
    document.getElementById("gen").disabled = true;
    const fd = new FormData();
    T2A.state.files.forEach(f => fd.append("files", f));
    try {
      const data = await T2A.api("/api/ingest", { method: "POST", body: fd });
      if (version !== T2A.state.ingestVersion) return false;
      T2A.state.bookText = data.bookText; T2A.state.chapters = data.chapters;
      document.getElementById("book-text").value = data.bookText;
      T2A.state.ingestReady = data.chapters.length > 0;
      if (T2A.state.ingestReady) Onboarding.advanceTo(2);
      document.getElementById("gen").disabled = !T2A.state.ingestReady;
      document.getElementById("chcount").textContent = `· ${data.chapters.length}`;
      chaps.innerHTML = data.chapters.map(c =>
        `<div class="chapline"><span class="ci">${c.index + 1}</span>
         <span class="ct">${T2A.esc(c.title)}</span><span class="cc">${c.chars.toLocaleString()} chars</span></div>`).join("");
      return T2A.state.ingestReady;
    } catch (e) {
      if (version === T2A.state.ingestVersion) {
        T2A.state.bookText = ""; T2A.state.chapters = []; T2A.state.ingestReady = false;
        document.getElementById("gen").disabled = true; T2A.alert("Ingest failed: " + e.message);
      }
      return false;
    }
  },

  stopPreview({ resetButton = true } = {}) {
    this.previewVersion++;
    if (this.previewController) {
      try { this.previewController.abort(); } catch {}
      this.previewController = null;
    }
    if (this.previewAudio) {
      const audio = this.previewAudio;
      this.previewAudio = null;
      audio.onended = null;
      audio.onerror = null;
      try { if (typeof audio.pause === "function") audio.pause(); } catch {}
    }
    if (this.previewCleanup) {
      const fn = this.previewCleanup;
      this.previewCleanup = null;
      try { fn(); } catch {}
    } else if (this.previewUrl) {
      const url = this.previewUrl;
      this.previewUrl = null;
      try { URL.revokeObjectURL(url); } catch {}
    }
    if (resetButton) {
      const btn = document.getElementById("f-prev");
      if (btn) {
        btn.textContent = "▶ Preview";
        if (typeof btn.setAttribute === "function") btn.setAttribute("aria-busy", "false");
      }
    }
  },

  async preview() {
    const btn = document.getElementById("f-prev");
    if (!btn) return;
    this.stopPreview({ resetButton: false });
    const version = this.previewVersion;
    const voice = T2A.state.voice;
    const controller = typeof AbortController === "function" ? new AbortController() : null;
    this.previewController = controller;
    const ownsButton = () => {
      const tab = document.getElementById("tab-create");
      return version === this.previewVersion &&
        (!tab || !tab.hidden) &&
        document.getElementById("f-prev") === btn;
    };
    const isCurrent = () => ownsButton() && T2A.state.voice === voice;
    btn.textContent = "Loading preview…";
    if (typeof btn.setAttribute === "function") btn.setAttribute("aria-busy", "true");
    let cleanup = null;
    try {
      const opts = {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ voice }),
      };
      if (controller) opts.signal = controller.signal;
      const r = await fetch("/api/voice-preview", opts);
      if (!isCurrent()) return;
      if (!r.ok) {
        const text = await r.text();
        if (!isCurrent()) return;
        throw Object.assign(new Error(T2A.friendly(text, r.status)), { safe: true });
      }
      const blob = await r.blob();
      if (!isCurrent()) return;
      const url = URL.createObjectURL(blob);
      const audio = new Audio(url);
      let revoked = false;
      cleanup = () => {
        if (this.previewAudio === audio) this.previewAudio = null;
        if (this.previewUrl === url) this.previewUrl = null;
        if (this.previewCleanup === cleanup) this.previewCleanup = null;
        audio.onended = null;
        audio.onerror = null;
        if (!revoked) {
          revoked = true;
          URL.revokeObjectURL(url);
        }
      };
      this.previewAudio = audio;
      this.previewUrl = url;
      this.previewCleanup = cleanup;
      audio.onended = audio.onerror = cleanup;
      await audio.play();
      if (!isCurrent()) {
        try { if (typeof audio.pause === "function") audio.pause(); } catch {}
        cleanup();
      }
    } catch (e) {
      if (cleanup) cleanup();
      if (isCurrent()) T2A.alert(T2A.safeMsg(e, "Preview failed. Please try again."));
    } finally {
      if (this.previewController === controller) this.previewController = null;
      if (ownsButton()) {
        btn.textContent = "▶ Preview";
        if (typeof btn.setAttribute === "function") btn.setAttribute("aria-busy", "false");
        if (T2A.state.voice === voice) T2A.refreshHealth();
      }
    }
  },

  async generate() {
    if (!T2A.state.ingestReady && !await this.refreshChapters()) return;
    const gen = document.getElementById("gen"); gen.disabled = true;
    const prog = document.getElementById("prog"); prog.hidden = false;
    const body = {
      bookText: T2A.state.bookText, voice: T2A.state.voice, speed: T2A.state.speed,
      title: document.getElementById("f-title").value, author: document.getElementById("f-author").value };
    let jobId;
    try {
      const cover = document.getElementById("f-cover").files[0];
      let res;
      if (cover) {
        const form = new FormData();
        Object.entries(body).forEach(([key, value]) => {
          // Sent as a file: a form field this size is refused over 1 MB.
          if (key === "bookText") form.append("bookFile", new Blob([value], { type: "text/plain" }), "book.txt");
          else form.append(key, value);
        });
        form.append("cover", cover);
        res = await T2A.api("/api/render-upload", { method: "POST", body: form });
      } else {
        res = await T2A.api("/api/render", { method: "POST",
          headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
      }
      jobId = res.jobId;
      localStorage.setItem("text2audio.activeJob", jobId);
      T2A.state.activeJob = jobId;
      Onboarding.advanceTo(3);
    } catch (e) { T2A.alert(T2A.safeMsg(e, "Could not start render")); T2A.refreshHealth(); gen.disabled = false; return; }

    this.attachRender(jobId);
  },

  resumeActiveRender() {
    const jobId = T2A.state.activeJob || localStorage.getItem("text2audio.activeJob");
    if (!jobId || !/^[0-9a-f]{6,32}$/.test(jobId)) return;
    const prog = document.getElementById("prog");
    const gen = document.getElementById("gen");
    prog.hidden = false; gen.disabled = true;
    document.getElementById("pmsg").textContent = "Reconnecting to the current render…";
    this.attachRender(jobId);
  },

  attachRender(jobId) {
    if (T2A.state.activeSource && T2A.state.activeJob === jobId) return;
    if (T2A.state.activeSource) T2A.state.activeSource.close();
    T2A.state.activeJob = jobId;
    const t0 = Date.now();
    const src = new EventSource(`/api/render/${jobId}/stream`);
    T2A.state.activeSource = src;
    document.getElementById("cancel-render").setAttribute("aria-disabled", "false");
    const isCurrent = () => T2A.state.activeSource === src && T2A.state.activeJob === jobId;
    const finish = () => {
      src.close();
      localStorage.removeItem("text2audio.activeJob");
      T2A.state.activeJob = null;
      T2A.state.activeSource = null;
      document.getElementById("cancel-render").setAttribute("aria-disabled", "true");
      document.getElementById("gen").disabled = !T2A.state.ingestReady || !T2A.state.files.length;
    };
    src.onmessage = ev => {
      if (!isCurrent()) return;
      const e = JSON.parse(ev.data);
      if (e.type === "progress") {
        document.getElementById("barf").style.width = e.percent + "%";
        document.getElementById("ppct").textContent = e.percent + "%";
        const el = (Date.now() - t0) / 1000;
        const eta = e.percent > 0 ? Math.round(el / e.percent * (100 - e.percent)) : 0;
        document.getElementById("pmsg").textContent =
          `Chapter ${e.chapterIndex + 1} of ${e.chapterCount} · ${e.chapterTitle} — ETA ${eta}s`;
        T2A.state.renderProgress = { percent: e.percent,
          message: document.getElementById("pmsg").textContent };
        document.querySelector("#prog .bar")?.setAttribute("aria-valuenow", String(e.percent));
      } else if (e.type === "done") {
        document.getElementById("barf").style.width = "100%";
        document.getElementById("ppct").textContent = "100%";
        document.getElementById("pmsg").textContent = "Done ✓";
        finish();
        T2A.state.firstValue = true; Onboarding.complete(); T2A.refreshHealth();
        if (typeof e.libraryId === "string" && e.libraryId) T2A.showReadyAudiobook(e.libraryId);
      } else if (e.type === "error") {
        const msg = e.friendly || T2A.friendly(e.message);
        document.getElementById("pmsg").textContent = msg; T2A.alert(msg); T2A.refreshHealth();
        finish();
      }
    };
    src.onerror = () => {
      if (!isCurrent()) return;
      if (src.readyState === EventSource.CLOSED) {
        document.getElementById("gen").disabled = !T2A.state.ingestReady || !T2A.state.files.length;
        document.getElementById("pmsg").textContent = "Connection lost";
        T2A.alert("Connection to the render was lost");
      } else {
        document.getElementById("pmsg").textContent = "Reconnecting to render…";
      }
    };
  },

  async applyEditedText() {
    const text = document.getElementById("book-text").value;
    try {
      const data = await T2A.api("/api/parse-text", { method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ text, title: document.getElementById("f-title").value }) });
      T2A.state.bookText = text; T2A.state.chapters = data.chapters;
      T2A.state.ingestReady = true;
      document.getElementById("chcount").textContent = `· ${data.chapters.length}`;
      document.getElementById("chaps").innerHTML = data.chapters.map(c =>
        `<div class="chapline"><span class="ci">${c.index + 1}</span><span class="ct">${T2A.esc(c.title)}</span><span class="cc">${c.chars.toLocaleString()} chars</span></div>`).join("");
      document.getElementById("gen").disabled = Boolean(T2A.state.activeJob);
      T2A.toast("Manuscript edits applied");
    } catch (e) { T2A.toast("Could not apply edits: " + e.message); }
  },

  async cancelRender() {
    const jobId = T2A.state.activeJob;
    if (!jobId || !confirm("Cancel the current render? Partial output will be removed.")) return;
    try {
      await T2A.api(`/api/render/${jobId}`, { method: "DELETE" });
      document.getElementById("pmsg").textContent = "Cancelling…";
    } catch (e) { T2A.toast("Could not cancel: " + e.message); }
  },
};
