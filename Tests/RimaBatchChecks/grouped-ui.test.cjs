const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const path = require('node:path');
const scripts = path.join(__dirname, '../../TaxWebAppCore8/wwwroot/Content/MyJS');

class Element {
    constructor(tag = 'div') { this.tagName = tag; this.children = []; this.dataset = {}; this.style = {}; this.listeners = {}; this.value = ''; this.selectedOptions = []; this.textContent = ''; this.classList = { add() {} }; }
    appendChild(x) { this.children.push(x); return x; }
    append(...xs) { xs.forEach(x => this.appendChild(x)); }
    replaceChildren(...xs) { this.children = xs; }
    get cells() { return this.children; }
    setAttribute() {}
    addEventListener(name, fn) { this.listeners[name] = fn; }
    querySelector(tag) { return this.children.find(x => x.tagName === tag); }
}
const id = index => `00000000-0000-0000-0000-${String(index).padStart(12, '0')}`;

async function inquiryChecks(count, failSecond = false) {
    const names = ['omidInquiryPage', 'txtFromDate', 'txtToDate', 'cmdStat', 'cmbStores', 'btnSearchInq', 'omidInquirySubmit',
        'btnExportExcelInq', 'btnCheckConnection1', 'omidInquirySelectAll', 'omidInquiryRows', 'omidInquiryStatus', 'frmSearch', 'menu-inquiry'];
    const elements = Object.fromEntries(names.map(name => [name, new Element()]));
    elements.omidInquiryPage.dataset = { provider: 'RimaCalculate', listUrl: '/list', inquiryUrl: '/inquire', statusUrl: '/status', storesUrl: '/stores' };
    elements.txtFromDate.value = '1405/09/01'; elements.txtToDate.value = '1405/09/22';
    const sourceRows = Array.from({ length: count }, (_, index) => ({ InvoiceId: id(index + 1), InvoiceNumber: index + 1, State: 'Pending', InquiryMessage: 'وضعیت محلی' }));
    const calls = [];
    const context = {
        console, Intl, URL, Set, Map, Date, JSON, Blob, setTimeout: () => { throw Error('Rima must not start Omid background polling'); }, clearTimeout() {},
        window: { location: { origin: 'http://localhost' } }, document: { getElementById: name => elements[name], createElement: tag => new Element(tag) },
        $: () => ({ on() {} }), OmidStoreFilter: { init() {} },
        fetch: async (url, options) => {
            if (url === '/stores') return { ok: true, json: async () => ({ success: true, data: [] }) };
            if (String(url).startsWith('http://localhost/list')) return { ok: true, json: async () => ({ success: true, data: sourceRows }) };
            assert.equal(url, '/inquire', 'Only explicit Rima inquiries may be requested');
            const batch = JSON.parse(options.body); calls.push(batch);
            assert.equal(elements.omidInquirySubmit.disabled, true, 'Duplicate submission stays disabled during every batch');
            if (failSecond && calls.length === 2) return { ok: false, json: async () => ({ success: false, message: 'خطای ارتباط آزمایشی' }) };
            return { ok: true, json: async () => ({ success: true, data: batch.slice().reverse().map(invoiceId => {
                const index = Number(invoiceId.slice(-12));
                return { InvoiceId: invoiceId.toUpperCase(), State: index % 3 === 0 ? 'Failed' : index % 3 === 1 ? 'Accepted' : 'Pending',
                    InquiryMessage: 'نتیجه اختصاصی ' + index + ' <script>test</script>', InquirySource: 'استعلام‌شده از سامانه مودیان', InquiryFailed: false };
            }) }) };
        }
    };
    vm.createContext(context);
    const source = fs.readFileSync(path.join(scripts, 'OmidInquiry.js'), 'utf8')
        .replace('    loadStores();', '    globalThis.testApi = {loadInvoices, inquireSelected};\n    loadStores();');
    vm.runInContext(source, context);
    await context.testApi.loadInvoices();
    for (const row of elements.omidInquiryRows.children) { const checkbox = row.cells[0].children[0]; checkbox.checked = true; checkbox.listeners.change(); }
    await context.testApi.inquireSelected();
    const sizes = failSecond ? [100, 100] : Array.from({ length: Math.ceil(count / 100) }, (_, index) => Math.min(100, count - index * 100));
    assert.deepEqual(calls.map(batch => batch.length), sizes);
    assert.equal(new Set(calls.flat()).size, calls.flat().length, 'Each selected invoice is queried at most once');
    assert.equal(elements.btnSearchInq.disabled, false);
    assert.equal(elements.btnExportExcelInq.disabled, false);
    if (failSecond) assert.match(elements.omidInquiryStatus.textContent, /خطای ارتباط آزمایشی/);
    else {
        assert.match(elements.omidInquiryStatus.textContent, new RegExp(`${count} فاکتور بررسی شد`));
        assert.match(elements.omidInquiryStatus.textContent, new RegExp(`خطا: ${Math.floor(count / 3)}$`));
        for (const row of elements.omidInquiryRows.children) {
            const index = Number(row.dataset.invoiceId.slice(-12));
            const note = row.cells[10].children[0];
            assert.equal(note.textContent, 'نتیجه اختصاصی ' + index + ' <script>test</script>', 'Unordered results remain attached to their own invoice');
            assert.equal(note.children.length, 0, 'Service messages are literal text');
            assert.equal(row.cells[0].children[0].disabled, index % 3 !== 2, 'Only pending invoices remain selectable');
        }
    }
    console.log(`PASS: Rima inquiry UI ${count} invoices${failSecond ? ', interrupted second batch' : ', unordered mixed states and exact error counts'}`);
}

async function sendChecks(script, count, failSecond = false) {
    const posted = [];
    const locks = [];
    let completed, failed;
    const document = {};
    const jquery = selector => selector === document ? { ready() {} } : new Proxy({ length: 1 }, { get(target, name) { return name in target ? target[name] : () => jquery(selector); } });
    jquery.post = async (url, payload) => {
        assert.equal(locks.at(-1), true, 'Send remains locked until the last batch finishes');
        posted.push(JSON.parse(JSON.stringify(payload)));
        if (failSecond && posted.length === 2) throw Error('fake network failure');
        return posted.reduce((n, batch) => n + batch.stringList.length, 0) < count
            ? { Partial: true } : { success: true, res: { Count: count } };
    };
    const context = { console, document, window: {}, $: jquery };
    vm.createContext(context);
    vm.runInContext(fs.readFileSync(path.join(scripts, script), 'utf8'), context);
    context.tblDoNotSend = { rows: () => ({ data: () => [
        ...Array.from({ length: count }, (_, i) => ({ InvoiceId: id(i + 1), StoreID: 1, BookerWorkstationID: 1, fSendState: 1 })),
        { InvoiceId: 'already-pending', fSendState: 2 }, { InvoiceId: 'already-accepted', fSendState: 4 }
    ] }) };
    context.TaxOperationStatus = { begin: async () => 'send-fixture', update() {}, complete: (_, result) => { completed = result; }, fail: (_, result) => { failed = result; } };
    context.setButtonsDesible = value => locks.push(value);
    context.getAllInvoiceList = () => {};
    context.OnchangeStat = () => {};
    await context.groupingSendForTaxWithParameter();
    assert.deepEqual(posted.map(batch => batch.stringList.length), failSecond ? [100, 100] :
        Array.from({ length: Math.ceil(count / 100) }, (_, i) => Math.min(100, count - i * 100)));
    assert.ok(posted.every(batch => batch.SumCount === count && batch.operationId === 'send-fixture'));
    assert.equal(new Set(posted.flatMap(batch => batch.stringList.map(row => row.InvoiceID))).size, posted.flatMap(batch => batch.stringList).length);
    assert.equal(locks.at(-1), false, 'Send unlocks after completion or HTTP failure');
    if (failSecond) assert.match(failed.message, /fake network failure/);
    else { assert.ok(completed); assert.equal(completed.succeeded, count); }
    console.log(`PASS: ${script} grouped send ${count} invoices${failSecond ? ', interrupted second batch' : ', 100-row chunks and duplicate-send guards'}`);
}

(async () => {
    for (const count of [1, 101, 250]) {
        await inquiryChecks(count);
        for (const script of ['SendInvoice.js', 'SendInvoice_old.js']) await sendChecks(script, count);
    }
    await inquiryChecks(250, true);
    for (const script of ['SendInvoice.js', 'SendInvoice_old.js']) await sendChecks(script, 250, true);
})().catch(error => { console.error(error); process.exitCode = 1; });
