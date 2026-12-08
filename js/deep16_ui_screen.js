/* deep16_ui_screen.js - FiT tile graphics display (tiles-only). */
class Deep16ScreenUI {
    constructor(ui) {
        this.ui = ui;
        this.mode = 'tiles';
        this.TILE_WIDTH = 640;
        this.TILE_HEIGHT = 360;
        this.screenBaseAddress = 0xF1000;
        this.tileCanvas = null;
        this.tileCtx = null;
        this.tileImageData = null;
        this.overlayRepeatTimers = new Map();
        this.fullscreenActive = false;
        // A soft keyboard on iOS has no Ctrl key. The overlay button arms this
        // flag and the next printable key is sent as its control code.
        this.ctrlArmed = false;
        this.ctrlButton = null;
        this.initializeScreen();
    }

    initializeScreen() {
        const screenDisplay = document.getElementById('screen-display');
        if (!screenDisplay) return;

        screenDisplay.innerHTML = '';
        const canvas = document.createElement('canvas');
        canvas.id = 'screen-tile-canvas';
        canvas.className = 'screen-canvas visible';
        if (canvas.classList && canvas.classList.add) canvas.classList.add('visible');
        canvas.width = this.TILE_WIDTH;
        canvas.height = this.TILE_HEIGHT;
        screenDisplay.appendChild(canvas);
        if (screenDisplay.classList && screenDisplay.classList.add) screenDisplay.classList.add('tile-view');

        this.tileCanvas = canvas;
        if (typeof canvas.getContext === 'function') {
            this.tileCtx = canvas.getContext('2d');
            if (this.tileCtx) {
                this.tileCtx.imageSmoothingEnabled = false;
                if (typeof this.tileCtx.createImageData === 'function') {
                    this.tileImageData = this.tileCtx.createImageData(this.TILE_WIDTH, this.TILE_HEIGHT);
                }
            }
        }

        this.initializeOverlay(screenDisplay);
    }

    initializeOverlay(screenDisplay) {
        if (screenDisplay.querySelector('.screen-overlay')) return;
        const overlay = document.createElement('div');
        overlay.className = 'screen-overlay';

        const fsBtn = document.createElement('button');
        fsBtn.type = 'button';
        fsBtn.className = 'screen-overlay-btn screen-fullscreen-btn';
        fsBtn.setAttribute('aria-label', 'Toggle fullscreen screen');
        fsBtn.title = 'Toggle fullscreen screen';
        fsBtn.textContent = '⛶';
        fsBtn.addEventListener('click', (e) => {
            e.preventDefault();
            e.stopPropagation();
            this.toggleFullscreen();
        });
        overlay.appendChild(fsBtn);

        // iOS soft keyboards have no Ctrl key. Tap Ctrl, then the next key on
        // the soft keyboard is delivered as a control code (Ctrl-S, Ctrl-Q,
        // Ctrl-A, ...). It also gives a hardware keyboard a way to send a
        // control byte without stealing the browser's own shortcuts.
        const ctrlBtn = document.createElement('button');
        ctrlBtn.type = 'button';
        ctrlBtn.className = 'screen-overlay-btn screen-ctrl-btn';
        ctrlBtn.textContent = 'Ctrl';
        ctrlBtn.setAttribute('aria-label', 'Ctrl: send the next key as a control code');
        ctrlBtn.setAttribute('aria-pressed', 'false');
        ctrlBtn.title = 'Ctrl: the next key is a control code';
        ctrlBtn.addEventListener('pointerdown', (e) => {
            if (e.cancelable) e.preventDefault();
            e.stopPropagation();
            this.toggleCtrl();
        });
        ctrlBtn.addEventListener('contextmenu', (e) => e.preventDefault());
        overlay.appendChild(ctrlBtn);
        this.ctrlButton = ctrlBtn;

        const dpad = document.createElement('div');
        dpad.className = 'screen-dpad';
        const keys = [
            { key: 'up', label: 'Up', code: 0x10, text: '▲' },
            { key: 'left', label: 'Left', code: 0x02, text: '◀' },
            { key: 'right', label: 'Right', code: 0x06, text: '▶' },
            { key: 'down', label: 'Down', code: 0x0E, text: '▼' },
        ];
        keys.forEach(({ key, label, code, text }) => {
            const btn = document.createElement('button');
            btn.type = 'button';
            btn.className = `screen-overlay-btn screen-dpad-btn screen-dpad-${key}`;
            btn.setAttribute('aria-label', label);
            btn.title = label;
            btn.textContent = text;
            this.bindDpadButton(btn, code, key);
            dpad.appendChild(btn);
        });
        overlay.appendChild(dpad);

        screenDisplay.appendChild(overlay);

        document.addEventListener('fullscreenchange', () => this.syncFullscreenState());
        document.addEventListener('webkitfullscreenchange', () => this.syncFullscreenState());
        document.addEventListener('keydown', (e) => {
            if (e.key === 'Escape' && this.fullscreenActive && !document.fullscreenElement) {
                this.exitFullscreen();
            }
        });
    }

    syncCtrlButton() {
        if (!this.ctrlButton) return;
        if (this.ctrlButton.classList && typeof this.ctrlButton.classList.toggle === 'function') {
            this.ctrlButton.classList.toggle('active', this.ctrlArmed);
        }
        if (typeof this.ctrlButton.setAttribute === 'function') {
            this.ctrlButton.setAttribute('aria-pressed', this.ctrlArmed ? 'true' : 'false');
        }
    }

    focusTerminalKeyboard() {
        const hook = typeof document !== 'undefined' && document.getElementById
            ? document.getElementById('terminal-kbd-hook') : null;
        if (!hook || document.activeElement === hook) return;
        try { hook.focus({ preventScroll: true }); } catch (_) { try { hook.focus(); } catch (_) {} }
    }

    toggleCtrl() {
        this.ctrlArmed = !this.ctrlArmed;
        this.syncCtrlButton();
        // Tapping a button must not take the iOS soft keyboard away.
        if (this.ctrlArmed) this.focusTerminalKeyboard();
    }

    clearCtrl() {
        if (!this.ctrlArmed) return;
        this.ctrlArmed = false;
        this.syncCtrlButton();
    }

    // Turn the next printable key into its control byte. The UI calls this
    // before handing a key to the machine. A non-printable key (Enter, arrow,
    // Backspace) is passed through and disarms Ctrl.
    consumeCtrl(event, code) {
        if (!this.ctrlArmed) return code;
        this.clearCtrl();
        const key = event && typeof event.key === 'string' ? event.key : '';
        if (key.length !== 1) return code;
        const upper = key.toUpperCase();
        if (upper >= 'A' && upper <= 'Z') return upper.charCodeAt(0) & 0x1f;
        if (key === '[') return 0x1b;
        if (key === '\\') return 0x1c;
        if (key === ']') return 0x1d;
        if (key === '^') return 0x1e;
        if (key === '_') return 0x1f;
        return code;
    }

    bindDpadButton(btn, code, key) {
        const send = () => {
            this.clearCtrl();
            if (this.ui && typeof this.ui.kbdPushCode === 'function') this.ui.kbdPushCode(code);
        };
        const stop = () => {
            const timers = this.overlayRepeatTimers.get(key);
            if (timers) {
                clearTimeout(timers.delay);
                clearInterval(timers.repeat);
                this.overlayRepeatTimers.delete(key);
            }
            btn.classList.remove('active');
        };
        const start = (e) => {
            if (e.cancelable) e.preventDefault();
            e.stopPropagation();
            stop();
            btn.classList.add('active');
            send();
            const delay = setTimeout(() => {
                const repeat = setInterval(send, 90);
                this.overlayRepeatTimers.set(key, { delay: null, repeat });
            }, 300);
            this.overlayRepeatTimers.set(key, { delay, repeat: null });
        };
        btn.addEventListener('pointerdown', start);
        btn.addEventListener('pointerup', stop);
        btn.addEventListener('pointercancel', stop);
        btn.addEventListener('pointerleave', stop);
        btn.addEventListener('contextmenu', (e) => e.preventDefault());
    }

    toggleFullscreen() {
        if (this.fullscreenActive) this.exitFullscreen();
        else this.enterFullscreen();
    }

    setTerminalHookSuppressed(suppressed) {
        const hook = document.getElementById('terminal-kbd-hook');
        if (!hook) return;
        hook.readOnly = !!suppressed;
        if (suppressed) {
            hook.setAttribute('inputmode', 'none');
            if (document.activeElement === hook) hook.blur();
        } else {
            hook.removeAttribute('readonly');
            hook.removeAttribute('inputmode');
        }
    }

    async enterFullscreen() {
        const display = document.getElementById('screen-display');
        if (!display) return;
        this.fullscreenActive = true;
        document.body.classList.add('screen-fullscreen');
        this.syncFullscreenButton();
        this.setTerminalHookSuppressed(true);
        try {
            const fsEl = document.fullscreenElement || document.webkitFullscreenElement;
            const req = display.requestFullscreen || display.webkitRequestFullscreen;
            if (!fsEl && req) await req.call(display);
        } catch (_) {
            // CSS fullscreen still applies.
        }
        this.refreshLayout();
    }

    async exitFullscreen() {
        this.fullscreenActive = false;
        document.body.classList.remove('screen-fullscreen');
        this.syncFullscreenButton();
        this.setTerminalHookSuppressed(false);
        try {
            const fsEl = document.fullscreenElement || document.webkitFullscreenElement;
            const exit = document.exitFullscreen || document.webkitExitFullscreen;
            if (fsEl && exit) await exit.call(document);
        } catch (_) {
            // ignore
        }
        this.refreshLayout();
    }

    syncFullscreenState() {
        const fsEl = document.fullscreenElement || document.webkitFullscreenElement;
        if (!fsEl && this.fullscreenActive) {
            this.fullscreenActive = false;
            document.body.classList.remove('screen-fullscreen');
            this.syncFullscreenButton();
            this.setTerminalHookSuppressed(false);
            this.refreshLayout();
        }
    }

    syncFullscreenButton() {
        const btn = document.querySelector('.screen-fullscreen-btn');
        if (!btn) return;
        btn.textContent = this.fullscreenActive ? '✕' : '⛶';
        btn.title = this.fullscreenActive ? 'Exit fullscreen screen' : 'Toggle fullscreen screen';
        btn.setAttribute('aria-label', btn.title);
    }

    refreshLayout() {
        if (this.ui) {
            if (typeof this.ui.updateHeaderHeight === 'function') this.ui.updateHeaderHeight();
            if (typeof this.ui.syncHeaderWidths === 'function') this.ui.syncHeaderWidths();
            if (this.ui.memoryUI && typeof this.ui.memoryUI.updateMemoryDisplayHeight === 'function') {
                this.ui.memoryUI.updateMemoryDisplayHeight();
            }
        }
    }

    setConsoleView(_mode) {
        this.mode = 'tiles';
        this.applyConsoleVisibility();
        this.updateScreenDisplay();
        return this.mode;
    }

    applyConsoleVisibility() {
        const display = document.getElementById('screen-display');
        if (display && display.classList) display.classList.add('tile-view');
        if (this.tileCanvas && this.tileCanvas.classList) this.tileCanvas.classList.add('visible');
    }

    updateScreenDisplay() {
        this.updateTileDisplay();
    }

    updateTileDisplay() {
        const engine = this.ui && this.ui.tileEngine;
        if (!engine || !this.tileCtx || !this.tileImageData) return;
        const pixels = engine.render();
        this.tileImageData.data.set(pixels);
        this.tileCtx.putImageData(this.tileImageData, 0, 0);
    }

    setActive(flag) {
        const screenDisplay = document.getElementById('screen-display');
        if (!screenDisplay) return;
        if (flag) screenDisplay.classList.add('screen-active');
        else {
            screenDisplay.classList.remove('screen-active');
            this.clearCtrl();
        }
    }

    // The text screen is gone: the FiT canvas is the whole display. The few
    // methods the IDE core still calls are kept as no-ops, so the callers do
    // not have to know which screen they are talking to.
    isScreenMemory(_address) { return false; }
    handleScreenMemoryWrite(_address, _value) {}
    applyColumnMode() {}
    feedConsole(_bytes) {}
}
