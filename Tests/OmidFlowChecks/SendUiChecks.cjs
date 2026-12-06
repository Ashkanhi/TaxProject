const fs = require('fs');
const vm = require('vm');
const assert = require('assert');

function createScenario(options = {}) {
    const calls = [], events = [], alerts = [];
    const selected = Array.from({ length: options.count || 3 }, (_, i) => ({ InvoiceId: `invoice-${i + 1}`, StoreID: 1, BookerWorkstationID: 1, fSendState: 1 }));
    const controls = new Map();
    let active = 0, maxActive = 0, refreshes = 0;
    const document = {};
    function $(selector) {
        if (selector === document) return { ready() {} };
        if (!controls.has(selector)) controls.set(selector, { visible: false, disabled: false });
        const state = controls.get(selector);
        return {
            prop(name, value) { state[name] = value; return this; },
            show() { state.visible = true; return this; },
            hide() { state.visible = false; return this; },
            val() { return ''; }
        };
    }
    $.ajax = async request => {
        if (request.url === '/SendInvoice/GetAllInvoice') {
            refreshes++;
            if (options.refreshFails) { request.error(); throw { statusText: 'error' }; }
            request.success({ success: true, Data: [] });
            return {};
        }
        const index = calls.length;
        calls.push(request);
        active++; maxActive = Math.max(maxActive, active);
        try {
            await Promise.resolve();
            if (options.beforeResponse) await options.beforeResponse(index);
            if (options.failAt === index) throw { statusText: 'timeout' };
            if (options.rejectAt === index) return { success: false, pendingCount: 1, errorCount: 2, message: 'خطای آزمایشی' };
            return { success: true, pendingCount: options.incomplete ? 1 : JSON.parse(request.data).length };
        } finally { active--; }
    };
    const context = {
        document, $, window: {}, console: { log() {} }, alert: message => alerts.push(message),
        TaxOperationStatus: {
            begin: async (connection, title, total) => { assert.equal(connection, null); events.push({ type: 'begin', total }); return 'test-op'; },
            update: (title, data) => events.push({ type: 'update', title, ...data }),
            complete: (title, data) => events.push({ type: 'complete', title, ...data }),
            fail: (title, data) => events.push({ type: 'fail', title, ...data })
        }
    };
    vm.createContext(context);
    vm.runInContext(fs.readFileSync('TaxWebAppCore8/wwwroot/Content/MyJS/OmidSendInvoice.js', 'utf8'), context);
    const table = { clear() { return table; }, draw() { return table; }, rows: () => ({ data: () => ({ toArray: () => selected }) }) };
    table.rows.add = () => table;
    context.tblDoNotSend = table;
    context.OnchangeStat = () => {};
    return { context, calls, events, alerts, controls, refreshes: () => refreshes, maxActive: () => maxActive };
}

(async () => {
    const success = createScenario();
    await success.context.sendSelectedInvoicesToOmid();
    assert.equal(success.calls.length, 1, 'all selections use exactly one POST');
    assert.deepEqual(JSON.parse(success.calls[0].data).map(row => row.InvoiceID), ['invoice-1', 'invoice-2', 'invoice-3']);
    assert(success.calls[0].timeout >= 300000);
    assert.equal(success.maxActive(), 1);
    assert(success.events.some(event => event.type === 'update' && event.total === 3 && /گروهی/.test(event.message)));
    assert(success.events.some(event => event.type === 'complete' && event.succeeded === 3));
    assert.equal(success.controls.get('#waiting').visible, false);
    assert.equal(success.context.omidSendInProgress, false);
    assert.equal(success.alerts.length, 0, 'blocking alerts do not leave the waiting message visible');
    assert.equal(success.refreshes(), 1);

    for (const option of [{ failAt: 0 }, { rejectAt: 0 }, { incomplete: true }, { refreshFails: true }]) {
        const failed = createScenario(option);
        await failed.context.sendSelectedInvoicesToOmid();
        assert.equal(failed.controls.get('#waiting').visible, false, 'waiting state is cleared on every exit');
        assert.equal(failed.context.omidSendInProgress, false);
        if (option.refreshFails) {
            assert.equal(failed.events.filter(event => event.type === 'fail').length, 0, 'refresh failure does not replace the send receipt summary');
        } else {
            assert.equal(failed.calls.length, 1, 'batch errors never trigger retries or single-send fallback');
            const failure = failed.events.find(event => event.type === 'fail');
            assert.equal(failure.succeeded, option.failAt === 0 ? 0 : 1, 'accepted receipt count is retained');
            assert.match(failure.message, /بررسی/);
        }
    }

    let release;
    const gate = new Promise(resolve => { release = resolve; });
    const doubleClick = createScenario({ beforeResponse: index => index === 0 ? gate : Promise.resolve() });
    const sending = doubleClick.context.sendSelectedInvoicesToOmid();
    await Promise.resolve();
    await doubleClick.context.sendSelectedInvoicesToOmid();
    release(); await sending;
    assert.equal(doubleClick.calls.length, 1, 'double-click cannot start another batch');
    const oversized = createScenario({ count: 101 });
    await oversized.context.sendSelectedInvoicesToOmid();
    assert.equal(oversized.calls.length, 0, 'oversized selection is rejected without splitting or sending');
    assert.equal(oversized.alerts.length, 1);
    const single = createScenario({ count: 1 });
    await single.context.sendSelectedInvoicesToOmid();
    assert.equal(JSON.parse(single.calls[0].data).length, 1);
    console.log('All Omid send UI checks passed. No server or real API accessed.');
})().catch(error => { console.error(error); process.exitCode = 1; });
