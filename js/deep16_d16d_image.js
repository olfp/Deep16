/* deep16_d16d_image.js - build the nano code images in the browser.
 *
 * The image is code only: the nano kernel from the editor plus, for D16D, the
 * showcase menu. Flappy, Frogger and Pac-Man are type-4 slices loaded from the
 * config flash by BDOS at run time; the builder still assembles them so the
 * renderer and the tests can place them at their segments.
 *
 * Placement mirrors scripts/make_image.mjs + make_showcase.mjs:
 *   - the flat kernel chapter is assembled with CONSOLE_UART, D16NANO, D16SEG
 *     (plus D16D and D16BOARD on D16D); the Forth float words live in the
 *     flat kernel at 0x417D when forthFloat is supplied;
 *   - D16D links asm/bios.asm as a dense relative chapter at CS=0x3000 origin 0
 *     and asm/ill_block.asm + asm/softfloat.asm as the dense system chapter at
 *     CS=0x3000:SYS_BASE (0x1000);
 *   - the showcase menu stays at physical 0x4A00 and runs as CS=0x04A0;
 *   - fill 0xFFFF; anything outside the flat window is reported, not written.
 *
 * The flat D16D image (with the chapters staged into free flat runs) is kept
 * word-for-word equal to the Node builder. scatterD16SEG() applies the same
 * format-2 chapter table the RTL flash loader uses.
 */
// The boot image carries only the BDOS read-slice core. These free flat-image
// runs carry its words to the board: the RTL windows in flash_boot.sv use the
// same four (source, destination, length) triples.
const BDOS_IMAGE_WORDS = 0x4000;   // the eight-slice chapter capacity
// Boot-only BDOS subset: entry/table/spi/slice_read, bdos_abort and its
// cells, bdos_read_slice, and bd_src_ds/es/dest. The full chapter is loaded
// from the `bdos` config slice after start.fth, so these four windows are all
// the boot image has to carry.
const BDOS_STAGE_WINDOWS = [
  { src: 0x0000, dst: 0x0000, len: 0xC5 },
  { src: 0x2EE5, dst: 0x01EA, len: 0x1D },
  { src: 0x6F5E, dst: 0x0588, len: 0x3F },
  { src: 0x67FD, dst: 0x06D2, len: 3 },
];

class Deep16D16DImage {
  // Stage the segment-relative chapters into free flat-image words: the BIOS
  // and system chapters are copied to CS=0x3000 by the format-2 table, and the
  // BDOS core is packed into the 0x4000-seg windows. The full BDOS chapter is
  // a config slice; the chapter images stay separate for the manifest and the
  // JS scatter.
  static bdosCore(bdos) {
    if (!bdos || !bdos.words) return null;
    const words = Array.from(bdos.words, (w) => w & 0xFFFF);
    const sym = bdos.symbols ?? {};
    const table = sym.BDOS_JTABLE ?? 0x0F;
    const unknown = sym.bdos_unknown ?? 0x2D;
    const count = sym.BDOS_FN_COUNT ?? 30;
    // Everything except version (0) and read-slice (11) returns the BDOS
    // error result until bd replaces this core with the full chapter.
    for (let fn = 0; fn < count; fn++) {
      if (fn !== 0 && fn !== 11) words[table + fn] = unknown;
    }
    return { ...bdos, words };
  }

  static chapterSpan(chapter) {
    if (!chapter || !chapter.words) return null;
    let lo = -1, hi = -1;
    for (let i = 0; i < chapter.words.length; i++) {
      if (chapter.words[i] !== 0xFFFF) {
        if (lo < 0) lo = i;
        hi = i;
      }
    }
    return lo < 0 ? null : { lo, hi, count: hi - lo + 1 };
  }

  static freeRuns(words) {
    const runs = [];
    let start = -1;
    for (let i = 0; i < words.length; i++) {
      const free = words[i] === 0xFFFF;
      if (free && start < 0) start = i;
      if (!free && start >= 0) { runs.push({ start, len: i - start }); start = -1; }
    }
    if (start >= 0) runs.push({ start, len: words.length - start });
    return runs;
  }

  // Stage the segment-relative chapters into free flat-image words. The BIOS
  // and system chapters are copied to CS=0x3000 by the format-2 chapter table;
  // the BDOS core is packed into the dedicated 0x4000 windows. The allocator is
  // deterministic (largest free run first) and shared by the Node and browser
  // builders.
  static stageChapters(words, { bios = null, bdos = null, bdosCore = null, sys = null } = {}) {
    if (!words || typeof words.length !== 'number') throw new Error('stageChapters needs the flat image');
    const core = bdosCore ?? this.bdosCore(bdos);
    if (core && core.words) {
      for (const win of BDOS_STAGE_WINDOWS) {
        for (let i = 0; i < win.len; i++) {
          const address = win.src + i;
          if (address >= words.length) throw new Error(`BDOS staging 0x${address.toString(16)} is outside the image`);
          if (words[address] !== 0xFFFF) {
            throw new Error(`BDOS staging collides at 0x${address.toString(16)}`);
          }
          words[address] = core.words[win.dst + i];
        }
      }
      let last = 0;
      for (let i = 0; i < bdos.words.length; i++) if (bdos.words[i] !== 0xFFFF) last = i + 1;
      if (last > BDOS_IMAGE_WORDS) {
        throw new Error(`BDOS chapter is ${last} words, past the ${BDOS_IMAGE_WORDS}-word staging plan`);
      }
    }

    const free = this.freeRuns(words);
    const takeRun = (need) => {
      // Largest-fitting run first keeps the chunk count small and stable.
      let best = -1;
      for (let i = 0; i < free.length; i++) {
        const r = free[i];
        if (r.len < need) continue;
        if (best < 0 || r.len > free[best].len ||
            (r.len === free[best].len && r.start < free[best].start)) best = i;
      }
      if (best < 0) throw new Error(`no free flat run can stage ${need} words`);
      const r = free[best];
      const at = r.start;
      r.start += need;
      r.len -= need;
      if (r.len === 0) free.splice(best, 1);
      return at;
    };

    const stageChapter = (chapter, { destBase = null } = {}) => {
      const span = this.chapterSpan(chapter);
      if (!span) return { windows: [] };
      const windows = [];
      let offset = 0;
      while (offset < span.count) {
        const need = span.count - offset;
        const run = free.filter((r) => r.len > 0)
          .sort((a, b) => b.len - a.len || a.start - b.start)[0];
        if (!run) throw new Error(`no free flat run for chapter at offset 0x${offset.toString(16)}`);
        const take = Math.min(need, run.len);
        const src = takeRun(take);
        for (let i = 0; i < take; i++) {
          const value = chapter.words[span.lo + offset + i] & 0xFFFF;
          if (words[src + i] !== 0xFFFF) {
            throw new Error(`chapter staging collides at 0x${(src + i).toString(16)}`);
          }
          words[src + i] = value;
        }
        windows.push({
          src,
          count: take,
          base: destBase === null ? span.lo + offset : destBase + offset,
        });
        offset += take;
      }
      return { windows, span };
    };

    const biosStage = bios && bios.words ? stageChapter(bios, { destBase: 0 }) : { windows: [] };
    const sysStage = sys && sys.words ? stageChapter(sys) : { windows: [] };
    return {
      bdosWindows: core && core.words ? BDOS_STAGE_WINDOWS.slice() : [],
      bdosCore: core,
      biosWindow: biosStage.windows.length ? { src: biosStage.windows[0].src,
                                                count: biosStage.windows[0].count } : null,
      biosWindows: biosStage.windows,
      sysWindows: sysStage.windows,
    };
  }

  // Assemble one nano kernel into the flat 24K image window. Under D16D the
  // BIOS and system chapters are linked as separate segment-relative chapters
  // at CS=0x3000 (BIOS offset 0, system offset SYS_BASE); forthFloat stays in
  // the flat kernel chapter. Non-D16D profiles keep the flat legacy layout.
  static resolveSource(request, { includeFiles = undefined, resolveInclude = undefined } = {}) {
    if (includeFiles && typeof includeFiles[request] === 'string') return includeFiles[request];
    if (typeof resolveInclude === 'function') return resolveInclude(request);
    return null;
  }

  static assembleNano({ kernel, softfloat = null, forthFloat = null, bdosBlock = null,
                        illBlock = null, bios = null, defines = {},
                        resolveInclude = undefined, includeFiles = undefined } = {}) {
    if (typeof Deep16Assembler !== 'function') throw new Error('Deep16Assembler is not loaded');
    if (typeof kernel !== 'string' || !kernel.trim()) throw new Error('nano image needs kernel source');
    if (softfloat !== null && (typeof softfloat !== 'string' || !softfloat.trim())) {
      throw new Error('softfloat source must be text');
    }
    if (forthFloat !== null && (typeof forthFloat !== 'string' || !forthFloat.trim())) {
      throw new Error('forthFloat source must be text');
    }
    if (forthFloat !== null && softfloat === null) {
      throw new Error('forthFloat needs the softfloat library');
    }

    const defs = {
      CONSOLE_UART: 1,
      D16NANO: 1,
      D16SEG: 1,
      ...defines,
    };
    if (defs.D16D && defs.D16SEG) defs.D16BOARD = 1;
    if (defs.D16D) defs.SYS_RELATIVE = 1;
    const sources = [kernel];
    if (softfloat !== null) {
      defs.FPU_KERNEL = 1;
      if (!defs.D16D) sources.push(softfloat);
    }
    if (forthFloat !== null) {
      defs.FPU_WORDS = 1;
      sources.push(forthFloat);
    }
    if (typeof Deep16Linker !== 'function') throw new Error('Deep16Linker is not loaded');
    const includeOptions = {};
    if (resolveInclude !== undefined) includeOptions.resolveInclude = resolveInclude;
    if (includeFiles !== undefined) includeOptions.includeFiles = includeFiles;

    let biosSource = bios;
    if (defs.D16D && biosSource === null) {
      biosSource = this.resolveSource('asm/bios.asm', includeOptions);
    }
    if (defs.D16D && (typeof biosSource !== 'string' || !biosSource.trim())) {
      throw new Error('D16D image needs the BIOS chapter source (asm/bios.asm)');
    }

    const chapters = [Deep16Linker.flat({ id: 'flat', sources })];
    if (defs.D16D) {
      chapters.push({ id: 'bios', seg: 0x3000, base: 0, relative: true, sources: [biosSource] });
      if (typeof illBlock === 'string' && illBlock.trim()) {
        const systemSources = [illBlock];
        if (softfloat !== null) systemSources.push(softfloat);
        chapters.push({ id: 'sys', seg: 0x3000, base: 0, relative: true, sources: systemSources });
      }
    }
    if (typeof bdosBlock === 'string' && bdosBlock.trim()) {
      chapters.push({ id: 'bdos', seg: 0x4000, base: 0, relative: true, sources: [bdosBlock] });
    }

    const imports = {};
    if (defs.D16D) {
      const hasSys = chapters.some((c) => c.id === 'sys');
      if (hasSys) imports.sys = ['bios_div16_call', 'bios_sdiv32', 'ill_pc_save_bios'];
      if (forthFloat !== null) {
        if (!hasSys) throw new Error('D16D forthFloat needs the system chapter (illBlock/softfloat)');
        imports.flat = ['i2f', 'u2f', 'f2i', 'fpu_sys_i2f_ret', 'fpu_sys_f2i_ret'];
      }
    }

    const WINDOW = (softfloat !== null || defs.D16D) ? 0x7000 : 0x6000;
    const linked = new Deep16Linker(Deep16Assembler).link({
      chapters,
      defines: defs,
      window: WINDOW,
      fill: 0xFFFF,
      flatChapter: 'flat',
      imports,
      ...includeOptions,
    });
    const result = { ...linked.flatView.result, symbols: { ...linked.symbols } };
    if (!linked.flatView.success || !result.success) {
      throw new Error('kernel does not assemble: ' + (linked.flatView.errors.join('; ') || result.errors.join('; ')));
    }

    const bdos = linked.chapters.find((c) => c.id === 'bdos') ?? null;
    const sys = linked.chapters.find((c) => c.id === 'sys') ?? null;
    const biosChapter = linked.chapters.find((c) => c.id === 'bios') ?? null;
    const relocated = defs.D16BOARD && result.symbols.forth_wl !== undefined
      ? this.relocateHeaders(linked.flatView.words, result)
      : { headerRanges: [], headerMap: {}, headerBase: 0, dictLimit: 0 };
    return {
      result,
      words: linked.flatView.words,
      outOfWindow: linked.flatView.outOfWindow,
      bdos: bdos ? { words: bdos.words, outOfWindow: bdos.outOfWindow, symbols: bdos.symbols ?? {} } : null,
      sys: sys ? { words: sys.words, outOfWindow: sys.outOfWindow, symbols: sys.symbols ?? {} } : null,
      bios: biosChapter ? { words: biosChapter.words, outOfWindow: biosChapter.outOfWindow,
                            symbols: biosChapter.symbols ?? {} } : null,
      dictFree: result.symbols.dict_free ?? 0,
      headerRanges: relocated.headerRanges,
      headerMap: relocated.headerMap,
      headerBase: relocated.headerBase,
      dictLimit: relocated.dictLimit,
    };
  }

  // The image invariants every scattered copy relies on. The Node builder has
  // the same checks in scripts/make_image.mjs; the IDE used to scatter without
  // consulting any of them, so a kernel that grew into the stacks still booted
  // in the browser and failed only on the board. `window` is the image length,
  // and D16SEG's return stack is a DS window, so the BIOS limit is the image
  // window rather than flat 0x5800.
  static checkImage(img) {
    const fail = [];
    const window = img.words.length;
    if (!img.bootImage && !(img.dictFree < 0x5800)) {
      fail.push(`dict_free 0x${img.dictFree.toString(16)} reaches the stacks (0x5800)`);
    }
    if (img.biosChapter) {
      if (img.biosEntry !== 0) {
        fail.push(`BIOS chapter entry at 0x${img.biosEntry.toString(16)}, expected offset 0`);
      }
      if (!(img.biosWords > 0 && img.biosWords <= 0xFFF)) {
        fail.push(`BIOS chapter is ${img.biosWords} words; a format-2 entry holds at most 4095`);
      }
    } else {
      if (img.dictFree > img.biosEntry) {
        fail.push(`dict_free 0x${img.dictFree.toString(16)} runs into the BIOS at 0x${img.biosEntry.toString(16)}`);
      }
      if (img.biosEntry !== 0x4A00) {
        fail.push(`BIOS at 0x${img.biosEntry.toString(16)}, expected 0x4a00`);
      }
      if (img.biosEntry + img.biosWords > window) {
        fail.push(`BIOS 0x${img.biosEntry.toString(16)}..0x${(img.biosEntry + img.biosWords - 1).toString(16)} ` +
                  `(${img.biosWords} words) overruns the image window at 0x${window.toString(16)}`);
      }
    }
    const unexpected = (img.outOfWindow ?? []).filter((a) => a !== 0xF0064);
    if (unexpected.length) {
      fail.push('words outside the window: ' + unexpected.map((a) => '0x' + a.toString(16)).join(', '));
    }
    if ((img.collisions ?? []).length && img.segmented !== false) {
      fail.push('blocks overwrite live kernel words at ' +
                img.collisions.map((a) => '0x' + a.toString(16)).join(', '));
    }
    if (fail.length) throw new Error('image is not valid:\n  - ' + fail.join('\n  - '));
    return true;
  }

  static biosWords(result) {
    const entry = result.symbols.bios_entry;
    let hi = 0;
    for (const c of result.memoryChanges) {
      if (c.address >= entry && c.address < 0x10000) hi = Math.max(hi, c.address);
    }
    return hi - entry + 1;
  }

  static chapterWordCount(chapter) {
    const span = this.chapterSpan(chapter);
    return span ? span.count : 0;
  }

  // The generic D16nano console used by the IDE. CONSOLE_PS2 keeps the
  // CONSOLE_UART output path, but reads input from the D16nano keyboard FIFO
  // instead of the serial UART.
  static buildNano({ kernel, softfloat = null, forthFloat = null, bdosBlock = null,
                     illBlock = null, bios = null, defines = {},
                     resolveInclude = undefined, includeFiles = undefined } = {}) {
    const image = this.assembleNano({
      kernel,
      softfloat,
      forthFloat,
      bdosBlock,
      illBlock,
      bios,
      defines: { CONSOLE_MIRROR: 1, CONSOLE_PS2: 1, ...defines },
      resolveInclude,
      includeFiles,
    });
    const result = image.result;
    const img = {
      words: image.words,
      outOfWindow: image.outOfWindow,
      bdos: image.bdos,
      sys: image.sys,
      bios: image.bios,
      collisions: [],
      dictFree: result.symbols.dict_free,
      biosEntry: result.symbols.bios_entry,
      biosWords: image.bios ? this.chapterWordCount(image.bios) : this.biosWords(result),
      biosChapter: !!image.bios,
      fpu: softfloat !== null,
      fpuWords: forthFloat !== null,
      symbols: result.symbols,
      headerRanges: image.headerRanges,
      headerMap: image.headerMap,
      dictLimit: image.dictLimit,
    };
    this.checkImage(img);
    return img;
  }

  // Scatter a flat D16SEG image into the physical map used by the board and
  // the JS core (rtl/flash/flash_boot.sv):
  //
  //   0x00000..last     flat image copy
  //   0x10000 + offset  DS=0x1000 copy of the kernel data, headers and high cells
  //   0x30000 + offset  BIOS chapter at 0, dense system chapter at SYS_BASE
  //   0x40000 + offset  BDOS core/chapter
  //
  // bootPtr is cleared in the flat and DS copies when supplied. That disables
  // the baked Forth boot script, so the IDE starts at the interactive prompt
  // instead of running the board's demo script. The image words themselves stay
  // unchanged and remain comparable with scripts/make_image.mjs.
  //
  // Returns the writes as { address, value } records. If memory is supplied,
  // the writes are also applied to it.
  // Phase 5a: move the built-in Forth headers and the DS-resident cells that
  // live above dict_free into the top of DS. Links and the forth_wl cell are
  // rewritten in the flat image; the flat sources stay for the loader and for
  // modules that still address them directly.
  static relocateHeaders(words, result) {
    const sym = result.symbols;
    const dictFree = sym.dict_free;
    const forthWl = sym.forth_wl;
    const headers = [];
    const seen = new Set();
    let h = words[forthWl];
    while (h !== 0 && h !== 0xFFFF && !seen.has(h)) {
      seen.add(h);
      const len = words[h + 1] & 0xFF;
      if (len === 0 || h + 3 + len >= words.length) {
        throw new Error(`bad Forth header at 0x${h.toString(16)}`);
      }
      headers.push({ old: h, size: 4 + len });
      h = words[h];
    }
    const above = headers.filter((x) => x.old >= dictFree).sort((a, b) => a.old - b.old);
    const ranges = [];
    let current = null;
    for (const x of above) {
      const end = x.old + x.size;
      if (!current || x.old > current.end + 0x120) {
        current = { src: x.old, end };
        ranges.push(current);
      } else {
        current.end = Math.max(current.end, end);
      }
    }
    const HEADER_BASE = 0xFB70;
    let cursor = HEADER_BASE;
    for (const r of ranges) {
      r.len = r.end - r.src;
      r.dst = cursor;
      cursor += r.len;
    }
    if (cursor > 0xFFB8) throw new Error('relocated Forth headers overrun the data window');
    const byOld = new Map();
    for (const x of above) {
      const r = ranges.find((y) => x.old >= y.src && x.old < y.end);
      if (!r) throw new Error(`header 0x${x.old.toString(16)} is outside a relocation range`);
      byOld.set(x.old, r.dst + (x.old - r.src));
    }
    for (const x of headers) {
      const link = words[x.old];
      if (byOld.has(link)) words[x.old] = byOld.get(link);
    }
    if (byOld.has(words[forthWl])) words[forthWl] = byOld.get(words[forthWl]);
    const headerMap = {};
    for (const [name, value] of Object.entries(sym)) {
      if (name.startsWith('h_') && byOld.has(value)) headerMap[name] = byOld.get(value);
    }
    return {
      headerRanges: ranges.map((r) => ({ src: r.src, len: r.len, dst: r.dst })),
      headerMap,
      headerBase: HEADER_BASE,
      dictLimit: 0xFB60,
    };
  }

  // Format-2 table entries: one destination each. The flat image is copied by
  // the canonical payload pass and is not listed. BIOS and the system chapter
  // are copied from their staged flat source runs into CS=0x3000.
  static chapterTable(bdosWindows = [], imageWords = 0x7000, dictFree = 0x3FC4,
                      headerRanges = [], staging = null) {
    const entries = [];
    if (dictFree && dictFree > 0x3000) {
      entries.push({ id: 1, seg: 0x1000, base: 0x3000, src: 0x3000,
                     count: dictFree - 0x3000 });
    }
    const biosWin = staging?.biosWindow;
    if (biosWin) {
      entries.push({ id: 2, seg: 0x3000, base: 0x0000,
                     src: biosWin.src, count: biosWin.count });
    }
    for (const win of staging?.sysWindows ?? []) {
      entries.push({ id: 6, seg: 0x3000, base: win.base,
                     src: win.src, count: win.count });
    }
    for (const win of bdosWindows) {
      entries.push({ id: 3, seg: 0x4000, base: win.dst, src: win.src, count: win.len });
    }
    for (const r of headerRanges) {
      entries.push({ id: 4, seg: 0x1000, base: r.dst, src: r.src, count: r.len });
    }
    // High DS cells: spi_caps + ps2_layout are adjacent in the kernel flat
    // source (0x4D20/0x4D21), then the keyboard ring.
    entries.push({ id: 5, seg: 0x1000, base: 0xFFC0, src: 0x4D20, count: 2 });
    entries.push({ id: 5, seg: 0x1000, base: 0xF000, src: 0x52C0, count: 0x86 });
    return entries.map((e) => ({ ...e, srcPairStart: e.src >> 1, flags: e.src & 1 }));
  }

  static scatterD16SEG(words, { bootPtr = null, bdos = null, bdosCore = null,
                                sys = null, bios = null, table = null, memory = null,
                                headerRanges = null, dictFree = null } = {}) {
    if (!words || typeof words.length !== 'number') {
      throw new Error('D16SEG scatter needs an image word array');
    }

    const writes = new Map();
    const put = (address, value) => writes.set(address >>> 0, value & 0xFFFF);
    const last = words.length - 1;

    for (let offset = 0; offset <= last; offset++) put(offset, words[offset]);
    if (table) {
      // The same table the flash loader reads. Source indices are flat image
      // words; an odd source starts on the high half of its pair.
      for (const entry of table) {
        const src = (entry.srcPairStart << 1) + (entry.flags & 1);
        const dst = (entry.seg << 4) + entry.base;
        for (let i = 0; i < entry.count; i++) put(dst + i, words[src + i]);
      }
    } else if (bios && bios.words) {
      const dsEnd = (dictFree ?? 0x3FC4) - 1;
      for (let offset = 0x3000; offset <= Math.min(dsEnd, last); offset++) {
        put(0x10000 + offset, words[offset]);
      }
      for (const r of headerRanges ?? []) {
        for (let i = 0; i < r.len; i++) put(0x10000 + r.dst + i, words[r.src + i]);
      }
      for (const r of [
        { src: 0x4D20, len: 0x002, dst: 0xFFC0 },
        { src: 0x52C0, len: 0x086, dst: 0xF000 },
      ]) {
        for (let i = 0; i < r.len; i++) put(0x10000 + r.dst + i, words[r.src + i]);
      }
      for (let offset = 0; offset < bios.words.length; offset++) {
        if (bios.words[offset] !== 0xFFFF) put(0x30000 + offset, bios.words[offset]);
      }
      if (sys && sys.words) {
        for (let offset = 0; offset < sys.words.length; offset++) {
          if (sys.words[offset] !== 0xFFFF) put(0x30000 + offset, sys.words[offset]);
        }
      }
      const core = bdosCore ?? bdos;
      if (core && core.words) {
        for (let offset = 0; offset < core.words.length; offset++) {
          if (core.words[offset] !== 0xFFFF) put(0x40000 + offset, core.words[offset]);
        }
      }
    } else {
      // Flat compatibility profile (non-D16D): the legacy BIOS is part of the
      // flat image at 0x4A00 and copied to CS=0x3000 as the old loader did.
      for (let offset = 0x3000; offset <= Math.min(0x57DC, last); offset++) {
        put(0x10000 + offset, words[offset]);
      }
      for (const r of [
        { src: 0x4D20, len: 0x001, dst: 0xFFC0 },
        { src: 0x57DC, len: 0x001, dst: 0xFFC1 },
        { src: 0x52C0, len: 0x086, dst: 0xF000 },
      ]) {
        for (let i = 0; i < r.len; i++) put(0x10000 + r.dst + i, words[r.src + i]);
      }
      for (let offset = 0x4A00; offset <= last; offset++) {
        put(0x30000 + (offset - 0x4A00), words[offset]);
      }
      if (sys && sys.words) {
        for (let offset = 0; offset < sys.words.length; offset++) {
          if (sys.words[offset] !== 0xFFFF) put(0x30000 + offset, sys.words[offset]);
        }
      }
      const core = bdosCore ?? bdos;
      if (core && core.words) {
        for (let offset = 0; offset < core.words.length; offset++) {
          if (core.words[offset] !== 0xFFFF) put(0x40000 + offset, core.words[offset]);
        }
      }
    }

    if (bootPtr !== null && bootPtr !== undefined) {
      put(bootPtr, 0);
      put(0x10000 + bootPtr, 0);
    }

    const changes = Array.from(writes, ([address, value]) => ({ address, value }));
    if (memory) {
      for (const change of changes) memory[change.address] = change.value;
    }
    return changes;
  }

  static build({ kernel, softfloat = null, forthFloat = null, bdosBlock = null,
                 illBlock = null, bios = null, showcase, flappy, flappyDefs,
                 pacmanMap, pacmanGame, frogger, defines = {}, packs = {},
                 resolveInclude = undefined, includeFiles = undefined } = {}) {
    if (typeof kernel !== 'string' || !kernel.trim()) throw new Error('D16D image needs kernel source');
    if (typeof showcase !== 'string') throw new Error('D16D image needs the showcase source');
    const includeOptions = {};
    if (resolveInclude !== undefined) includeOptions.resolveInclude = resolveInclude;
    if (includeFiles !== undefined) includeOptions.includeFiles = includeFiles;
    const assemblePart = (src) => new Deep16Assembler().assemble(src, includeOptions);

    // The board image carries the soft-float library so the D16D ILL handler
    // can execute trapped FPU words from the BIOS segment. Callers that do not
    // pass it get the pre-P4 image, which is what the generic nano builder uses.
    const bootImage = true;
    const kernelImage = this.assembleNano({
      kernel,
      softfloat,
      forthFloat: null,
      bdosBlock,
      illBlock,
      bios,
      defines: { D16D: 1, ...defines },
      resolveInclude,
      includeFiles,
    });
    const kres = kernelImage.result;
    const dictFree = bootImage ? 0 : kres.symbols.dict_free;
    const words = kernelImage.words;
    const outOfWindow = new Set(kernelImage.outOfWindow);

    const sres = assemblePart(showcase);
    if (!sres.success) throw new Error('showcase does not assemble: ' + sres.errors.join('; '));

    let fres = null;
    if (typeof flappy === 'string' && typeof flappyDefs === 'string') {
      fres = assemblePart(`${flappyDefs}\n${flappy}`);
      if (!fres.success) throw new Error('flappy does not assemble: ' + fres.errors.join('; '));
    }

    if (typeof pacmanMap !== 'string' || typeof pacmanGame !== 'string') {
      throw new Error('D16D image needs the pacman sources');
    }
    const pres = assemblePart(`${pacmanMap}\n${pacmanGame}`);
    if (!pres.success) throw new Error('pacman does not assemble: ' + pres.errors.join('; '));

    let gres = null;
    if (typeof frogger === 'string') {
      gres = assemblePart(frogger);
      if (!gres.success) throw new Error('frogger does not assemble: ' + gres.errors.join('; '));
    }

    const WINDOW = words.length;
    const SHOWCASE_BASE = 0x4A00;
    const collisions = [];
    for (const change of sres.memoryChanges) {
      if (change.address < 0 || change.address >= 0x10000) {
        throw new Error(`showcase address out of range: 0x${change.address.toString(16)}`);
      }
      const pa = SHOWCASE_BASE + change.address;
      if (pa < WINDOW) {
        // Same rule as scripts/make_image.mjs: only FILL gaps may be claimed.
        if (words[pa] !== 0xFFFF) collisions.push(pa);
        words[pa] = change.value & 0xFFFF;
      } else outOfWindow.add(pa);
    }
    // Pac-Man is only a config-flash slice; the block returned below feeds the
    // slice manifest, and the image itself never carries it.

    // The PS/2 layout tables are BIOS-owned data inside the BIOS chapter now;
    // no host overlay is written into the flat image.

    // Stage the segment chapters into free flat words for the flash loader.
    const staged = this.stageChapters(words, {
      bios: kernelImage.bios, bdos: kernelImage.bdos, sys: kernelImage.sys,
    });

    const block = (res, seg, pack, spritePack) => res === null ? null : (() => {
      const blockWords = res.memoryChanges.map((c) => [c.address, c.value & 0xFFFF])
        .sort((a, b) => a[0] - b[0]);
      const codeMax = blockWords.reduce((m, [a]) => Math.max(m, a), 0);
      let max = codeMax;
      if (pack) {
        for (let i = 0; i < pack.length; i++) blockWords.push([0x1000 + i, pack[i] & 0xFFFF]);
        max = Math.max(max, 0x1000 + pack.length - 1);
      }
      if (spritePack) {
        for (let i = 0; i < spritePack.length; i++) blockWords.push([0x2000 + i, spritePack[i] & 0xFFFF]);
        max = Math.max(max, 0x2000 + spritePack.length - 1);
      }
      if (pack || spritePack) blockWords.sort((a, b) => a[0] - b[0]);
      return { words: blockWords, seg, entry: 0, codeMax, max };
    })();

    const img = {
      words,
      outOfWindow: [...outOfWindow].sort((a, b) => a - b),
      bdos: kernelImage.bdos,
      bdosCore: staged.bdosCore,
      sys: kernelImage.sys,
      bios: kernelImage.bios,
      bdosWindows: staged.bdosWindows,
      biosWindows: staged.biosWindows,
      sysWindows: staged.sysWindows,
      headerRanges: kernelImage.headerRanges,
      headerMap: kernelImage.headerMap,
      dictLimit: kernelImage.dictLimit,
      format: defines.D16SEG !== 0 ? 2 : 1,
      chapterTable: defines.D16SEG !== 0
        ? this.chapterTable(staged.bdosWindows, words.length,
                            dictFree, kernelImage.headerRanges, staged) : null,
      collisions,
      bootImage,
      dictFree,
      biosEntry: kres.symbols.bios_entry,
      biosWords: kernelImage.bios ? this.chapterWordCount(kernelImage.bios) : this.biosWords(kres),
      biosChapter: !!kernelImage.bios,
      fpu: softfloat !== null,
      fpuWords: false,
      // The flat D16SEG=0 render harness deliberately lays the menu over the
      // flat BIOS at 0x4A00; only the segmented map has room for both.
      segmented: defines.D16SEG !== 0,
      symbols: kres.symbols,
      showcase: { words: sres.memoryChanges.map((c) => [c.address, c.value & 0xFFFF]) },
      flappy: block(fres, 0x5000, packs.flappy, packs.flappySprites),
      frogger: block(gres, 0x5000, packs.frogger, packs.froggerSprites),
      pacman: (() => {
        const b = block(pres, 0x5000, packs.pacman);
        return b && { ...b, codeEnd: pres.symbols.p_code_end };
      })(),
    };
    this.checkImage(img);
    return img;
  }
}
