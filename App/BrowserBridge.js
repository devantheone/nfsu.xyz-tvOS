(() => {
    'use strict';
    if (location.protocol !== 'https:' ||
        !['nfsu2.xyz', 'www.nfsu2.xyz'].includes(location.hostname)) return;

    const getNativePads = navigator.getGamepads?.bind(navigator);
    const nativePads = () => Array.from(getNativePads?.() ?? []);
    const nativePadAvailable = () => nativePads().some(Boolean);
    let virtualPad = null;
    let bridgeInstalled = false;

    try {
        Object.defineProperty(navigator, 'getGamepads', {
            configurable: true,
            value() {
                const pads = nativePads();
                if (pads.some(Boolean) || virtualPad === null) return pads;
                while (pads.length < 4) pads.push(null);
                pads[0] = virtualPad;
                return pads;
            }
        });
        bridgeInstalled = true;
    } catch (error) {
        console.warn('Controller-Brücke', error);
    }

    function updateController(state) {
        if (!bridgeInstalled) return;
        if (state === null || nativePadAvailable()) {
            if (virtualPad) {
                virtualPad.connected = false;
                const previous = virtualPad;
                virtualPad = null;
                announce('gamepaddisconnected', previous);
            }
            return;
        }
        const connectedNow = virtualPad === null;
        virtualPad ??= { id: 'Xbox Controller (tvOS)', index: 0, connected: true, mapping: 'standard' };
        virtualPad.timestamp = performance.now();
        virtualPad.axes = state.axes;
        virtualPad.buttons = state.buttons.map(([value, pressed]) => ({
            value, pressed, touched: value > 0
        }));
        if (connectedNow) announce('gamepadconnected', virtualPad);
    }

    function announce(name, pad) {
        const event = new Event(name);
        Object.defineProperty(event, 'gamepad', { value: pad });
        window.dispatchEvent(event);
    }

    let hovered;
    function navigate(x, y, scroll, select) {
        const clientX = Math.min(innerWidth - 1, Math.max(0, x * innerWidth));
        const clientY = Math.min(innerHeight - 1, Math.max(0, y * innerHeight));
        const target = document.elementFromPoint(clientX, clientY);
        if (!target) return;

        if (scroll) {
            let container = target;
            while (container && container !== document.body) {
                if (/auto|scroll/.test(getComputedStyle(container).overflowY) &&
                    container.scrollHeight > container.clientHeight) break;
                container = container.parentElement;
            }
            (container && container !== document.body ? container : window).scrollBy(0, scroll);
        }

        const position = { clientX, clientY, bubbles: true, cancelable: true };
        if (hovered !== target) {
            hovered?.dispatchEvent(new MouseEvent('mouseout', position));
            target.dispatchEvent(new MouseEvent('mouseover', position));
            hovered = target;
        }
        target.dispatchEvent(new MouseEvent('mousemove', position));
        if (!select) return;

        target.dispatchEvent(new PointerEvent('pointerdown', { ...position, pointerType: 'mouse', buttons: 1 }));
        target.dispatchEvent(new MouseEvent('mousedown', { ...position, buttons: 1 }));
        target.closest('button, a, input, select, textarea, [tabindex]')?.focus({ preventScroll: true });
        target.dispatchEvent(new PointerEvent('pointerup', { ...position, pointerType: 'mouse' }));
        target.dispatchEvent(new MouseEvent('mouseup', position));
        target.dispatchEvent(new MouseEvent('click', position));
    }

    async function checkGPU() {
        const result = {
            webGPU: 'gpu' in navigator && Boolean(navigator.gpu),
            adapter: false,
            device: false,
            executed: false,
            fallback: null,
            isolated: self.crossOriginIsolated === true,
            sharedMemory: typeof SharedArrayBuffer !== 'undefined',
            nativeController: nativePadAvailable(),
            controllerBridge: bridgeInstalled
        };
        if (!result.webGPU) return result;

        let device;
        try {
            const adapter = await navigator.gpu.requestAdapter();
            if (!adapter) return result;
            result.adapter = true;
            result.fallback = adapter.info?.isFallbackAdapter ?? adapter.isFallbackAdapter ?? null;
            device = await adapter.requestDevice();
            result.device = true;

            const source = device.createBuffer({
                size: 4, usage: GPUBufferUsage.COPY_SRC, mappedAtCreation: true
            });
            new Uint32Array(source.getMappedRange())[0] = 42;
            source.unmap();
            const destination = device.createBuffer({
                size: 4, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ
            });
            const encoder = device.createCommandEncoder();
            encoder.copyBufferToBuffer(source, 0, destination, 0, 4);
            device.queue.submit([encoder.finish()]);
            await destination.mapAsync(GPUMapMode.READ);
            result.executed = new Uint32Array(destination.getMappedRange())[0] === 42;
            destination.unmap();
        } catch (error) {
            result.error = String(error);
        } finally {
            device?.destroy();
        }
        return result;
    }

    function diagnostics() {
        let timeout;
        return Promise.race([
            checkGPU(),
            new Promise(resolve => {
                timeout = setTimeout(() => resolve({ timeout: true }), 5000);
            })
        ]).finally(() => clearTimeout(timeout));
    }

    window.NFSU2TV = { diagnostics, navigate, updateController };
})();
