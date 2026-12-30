const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const path = require('node:path');

class Element {
    constructor(tag = 'div') { this.tag = tag; this.children = []; this.events = {}; this.value = ''; this.disabled = false; this.hidden = false; this.textContent = ''; this.classList = { add() {}, remove() {} }; }
    appendChild(child) { this.children.push(child); return child; }
    replaceChildren() { this.children = []; }
    addEventListener(name, handler) { this.events[name] = handler; }
    querySelectorAll(selector) {
        const found = [];
        const visit = node => { for (const child of node.children) { if (child.tag === selector) found.push(child); visit(child); } };
        visit(this); return found;
    }
}
const ids = new Map();
for (const name of ['rimaCancellationPage', 'cancelRows', 'cancelMessage', 'cancelHistory', 'cancelHistoryTitle',
    'cancelHistoryPanel', 'cancelConfirmDetail', 'cancelFrom', 'cancelTo', 'cancelStore', 'cancelNumber',
    'cancellationSearch', 'cancelConfirmSend', 'menu-rima-cancellation']) ids.set(name, new Element());
const page = ids.get('rimaCancellationPage');
page.children = [...ids.values()].filter(node => node !== page);
page.dataset = { listUrl: '/list', sendUrl: '/send', historyUrl: '/history', inquireUrl: '/inquire', storesUrl: '/stores' };
page.querySelector = () => ({ value: 'test-csrf-token' });
const document = { getElementById: name => ids.get(name), createElement: tag => new Element(tag), querySelectorAll: () => [] };
const calls = [];
let sendResolve, sendFail = false, currentState = null;
const injection = '<img src=x onerror=alert(1)>';
const sale = { invoiceId: 'original', invoiceNumber: '12345', invoiceDate: '1405/10/06', storeName: 'Store',
    customerName: injection, netPrice: 1100, fTaxID: 'A1119R0000000000000000', canCancel: true, cancellation: null };
const pending = { id: 'attempt', state: 'Pending', trackingId: 'receipt', canInquire: true, serial: 1000000000000, message: 'pending' };
const history = () => [{ cancellation: currentState, events: [{ operation: 'Send', createdUtc: '2026-12-27T00:00:00Z', message: injection, responseJson: injection }] }];
const fetch = async (url, options) => {
    calls.push({ url, options });
    const response = data => ({ ok: true, json: async () => data });
    if (url === '/stores') return response({ data: [{ StoreID: 1, Name: 'Store' }] });
    if (url.startsWith('/list')) return response({ data: [{ ...sale, canCancel: !currentState, cancellation: currentState }] });
    if (url.startsWith('/history')) return response({ data: currentState ? history() : [] });
    if (url === '/send') {
        await new Promise(resolve => { sendResolve = resolve; });
        currentState = { ...pending };
        if (sendFail) throw new Error('network timeout');
        return response({ data: currentState });
    }
    if (url === '/inquire') { currentState = { ...pending, state: 'Accepted', canInquire: false, message: 'approved' }; return response({ data: currentState }); }
    throw new Error('Unexpected request ' + url);
};
vm.runInNewContext(fs.readFileSync(path.join(__dirname, '../../TaxWebAppCore8/wwwroot/Content/MyJS/RimaCancellation.js'), 'utf8'),
    { document, window: { jQuery: () => ({ modal() {} }) }, fetch, URLSearchParams, console });
const tick = () => new Promise(resolve => setImmediate(resolve));
const buttons = () => ids.get('cancelRows').querySelectorAll('button');
async function search() { await ids.get('cancellationSearch').events.submit({ preventDefault() {} }); }
async function send() {
    buttons().find(button => button.textContent === 'ابطال').events.click();
    assert.match(ids.get('cancelConfirmDetail').textContent, /12345/);
    const work = ids.get('cancelConfirmSend').events.click();
    await tick();
    await ids.get('cancelConfirmSend').events.click();
    sendResolve(); await work;
}
(async () => {
    await tick(); await search();
    assert.equal(ids.get('cancelStore').children[0].value, 1);
    assert.equal(ids.get('cancelRows').children[0].children[3].textContent, injection, 'Buyer content is rendered as literal text');
    await send();
    assert.equal(calls.filter(call => call.url === '/send').length, 1, 'Double clicks cannot submit twice');
    const sent = calls.find(call => call.url === '/send');
    assert.equal(sent.options.headers.RequestVerificationToken, 'test-csrf-token');
    assert.deepEqual(JSON.parse(sent.options.body), { invoiceId: sale.invoiceId, originalTaxId: sale.fTaxID });
    assert(!buttons().some(button => button.textContent === 'ابطال'), 'Pending attempt removes the cancel action');
    assert(ids.get('cancelHistory').children.length > 0, 'History reloads after send');
    assert(page.querySelectorAll('button').every(button => !button.disabled), 'Controls unlock after send');
    await buttons().find(button => button.textContent === 'استعلام ابطال').events.click(); await tick();
    assert.equal(calls.filter(call => call.url === '/inquire').length, 1);
    assert(!buttons().some(button => button.textContent === 'استعلام ابطال'), 'Final approval removes the inquiry action');
    currentState = null; sendFail = true; await search(); await send();
    assert.match(ids.get('cancelMessage').textContent, /network timeout/, 'Network failure remains visible after refresh');
    assert(!buttons().some(button => button.textContent === 'ابطال'), 'Refresh after network failure discovers the durable pending attempt');
    assert(page.querySelectorAll('button').every(button => !button.disabled), 'Controls unlock after network failure');
    console.log('PASS: Cancellation confirmation, single send, CSRF token, receipt inquiry, safe text, history, and recovery after lost response');
})().catch(error => { console.error(error); process.exitCode = 1; });
