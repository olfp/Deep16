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

    bindDpadButton(btn, code, key) {
        const send = () => {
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
        else screenDisplay.classList.remove('screen-active');
    }

    // The text screen is gone: the FiT canvas is the whole display. The few
    // methods the IDE core still calls are kept as no-ops, so the callers do
    // not have to know which screen they are talking to.
    isScreenMemory(_address) { return false; }
    handleScreenMemoryWrite(_address, _value) {}
    applyColumnMode() {}
    feedConsole(_bytes) {}
}
