const { Plugin, Notice, FileSystemAdapter, moment } = require("obsidian");

const { execFile } = require("child_process");

const MARK = '<metadata id="doodle">';
const EMPTY = `<svg xmlns="http://www.w3.org/2000/svg" width="640" height="160" viewBox="0 0 640 160">\n${MARK}[]</metadata>\n</svg>\n`;

module.exports = class Doodle extends Plugin {
  async onload() {
    this.doodles = new Map(); // path -> has ink
    this.addCommand({ id: "insert", name: "Insert doodle", icon: "pencil", editorCallback: (editor) => this.insert(editor) });
    this.addRibbonIcon("pencil", "Insert doodle", () => {
      const editor = this.app.workspace.activeEditor?.editor;
      editor ? this.insert(editor) : new Notice("Open a note first");
    });
    this.registerEvent(this.app.workspace.on("editor-menu", (menu, editor) =>
      menu.addItem((i) => i.setTitle("Insert doodle").setIcon("pencil").onClick(() => this.insert(editor)))));

    const watch = (doc) => {
      this.registerDomEvent(doc, "mousedown", (e) => this.click(e), { capture: true });
      this.registerDomEvent(doc, "click", (e) => this.click(e), { capture: true });
      const seen = new MutationObserver(() => this.mark(doc));
      seen.observe(doc.body, { childList: true, subtree: true });
      this.register(() => seen.disconnect());
    };
    watch(document);
    this.registerEvent(this.app.workspace.on("window-open", (_, win) => watch(win.document)));

    this.app.workspace.onLayoutReady(async () => {
      this.registerEvent(this.app.vault.on("create", (f) => this.read(f)));
      this.registerEvent(this.app.vault.on("modify", async (f) => { if (await this.read(f)) this.refresh(f); }));
      this.registerEvent(this.app.vault.on("rename", (f, old) => { this.doodles.delete(old); this.read(f); }));
      this.registerEvent(this.app.vault.on("delete", (f) => this.doodles.delete(f.path)));
      await Promise.all(this.app.vault.getFiles().map((f) => this.read(f)));
      this.mark(document);
    });
  }

  async read(file) {
    if (file.extension !== "svg") return false;
    const text = await this.app.vault.read(file);
    if (!text.includes(MARK)) return this.doodles.delete(file.path), false;
    this.doodles.set(file.path, !text.includes(MARK + "[]"));
    return true;
  }

  async insert(editor) {
    const name = `Doodle ${moment().format("YYYY-MM-DD HH.mm.ss")}.svg`;
    const path = await this.app.fileManager.getAvailablePathForAttachment(name);
    const file = await this.app.vault.create(path, EMPTY);
    this.doodles.set(file.path, false);
    const before = editor.getCursor().ch ? "\n" : "";
    editor.replaceSelection(`${before}![[${file.name}]]\n`);
    this.open(file);
  }

  open(file) {
    const disk = this.app.vault.adapter;
    if (!(disk instanceof FileSystemAdapter)) return;
    const link = `doodle://open?file=${encodeURIComponent(disk.getFullPath(file.path))}`;
    execFile("/usr/bin/open", ["-b", "local.doodle", link], (error) => error && new Notice("Doodle isn’t installed on this Mac"));
  }

  /** The doodle an embed shows, or null. */
  fileOf(embed) {
    const link = embed?.getAttribute("src");
    if (!link) return null;
    const file = this.app.metadataCache.getFirstLinkpathDest(link.split("#")[0], this.app.workspace.getActiveFile()?.path ?? "");
    return file && this.doodles.has(file.path) ? file : null;
  }

  click(e) {
    if (e.button !== 0 || e.metaKey || !e.target.closest) return;
    const embed = e.target.closest(".internal-embed");
    if (e.target.closest(".edit-block-button")) return;
    const file = this.fileOf(embed);
    if (!file) return;
    e.preventDefault();
    e.stopPropagation();
    if (e.type === "click") this.open(file);
  }

  mark(doc) {
    doc.querySelectorAll(".internal-embed").forEach((embed) => {
      const file = this.fileOf(embed);
      embed.toggleClass("doodle-embed", !!file);
      embed.toggleClass("is-blank", !!file && !this.doodles.get(file.path));
    });
  }

  /** Shows new strokes at once, in every open note. */
  refresh(file) {
    const src = this.app.vault.getResourcePath(file);
    this.app.workspace.iterateAllLeaves((leaf) =>
      leaf.view.containerEl.querySelectorAll(".internal-embed").forEach((embed) => {
        const img = embed.querySelector("img");
        if (img && this.fileOf(embed) === file && img.src !== src) img.src = src;
      }));
    this.mark(document);
  }
};
