const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const path = require('node:path');

class Element {
    constructor(tag = 'div') { this.tagName = tag; this.children = []; this.dataset = {}; this.style = {}; this.listeners = {}; this.value = ''; this.selectedOptions = []; this.textContent = ''; this.classList = { add() {} }; }
    appendChild(value) { this.children.push(value); return value; }
    append(...values) { values.forEach(value => this.appendChild(value)); }
    replaceChildren(...values) { this.children = values; }
    get cells() { return this.children; }
    setAttribute() {}
    addEventListener(name, callback) { this.listeners[name] = callback; }
    querySelector(tag) { return this.children.find(value => value.tagName === tag); }
}
const id = value => `00000000-0000-0000-0000-${String(value).padStart(12, '0')}`;

(async () => {
    const names = ['omidInquiryPage', 'txtFromDate', 'txtToDate', 'cmdStat', 'cmbStores', 'btnSearchInq', 'omidInquirySubmit',
        'btnExportExcelInq', 'btnCheckConnection1', 'omidInquirySelectAll', 'omidInquiryRows', 'omidInquiryStatus', 'frmSearch', 'menu-inquiry'];
    const elements = Object.fromEntries(names.map(name => [name, new Element()]));
    elements.omidInquiryPage.dataset = { provider: 'RimaCalculate', listUrl: '/list', inquiryUrl: '/inquire', storesUrl: '/stores' };
    elements.txtFromDate.value = '1405/09/01'; elements.txtToDate.value = '1405/10/09';
    const records = [
        { InvoiceId: id(1), State: 'Pending', CanInquire: true, TrackingId: id(101), InquiryMessage: 'منتظر نتیجه' },
        { InvoiceId: id(2), State: 'Accepted', CanInquire: false, InquiryMessage: 'تأیید نهایی' },
        { InvoiceId: id(3), State: 'Failed', CanInquire: false, LastError: 'خطای نهایی <script>literal</script>', InquiryMessage: 'رد نهایی' },
        { InvoiceId: id(4), State: 'Failed', CanInquire: false, ErrorStage: 'Send', LastError: 'شناسه کالا یافت نشد', InquiryMessage: 'رد در ارسال؛ استعلام انجام نشده' },
        { InvoiceId: id(5), State: 'Pending', CanInquire: false, ErrorStage: 'Reference', LastError: 'شماره پیگیری ثبت نشده' }
    ];
    const requests = [];
    const context = {
        console, Intl, URL, Set, Map, Date, JSON, Blob, setTimeout: () => { throw Error('No automatic Rima inquiry polling'); }, clearTimeout() {},
        window: { location: { origin: 'http://localhost' } }, document: { getElementById: name => elements[name], createElement: tag => new Element(tag) },
        $: () => ({ on() {} }), OmidStoreFilter: { init() {} },
        fetch: async (url, options) => {
            if (url === '/stores') return { ok: true, json: async () => ({ success: true, data: [] }) };
            if (String(url).startsWith('http://localhost/list')) return { ok: true, json: async () => ({ success: true, data: records.map(value => ({ ...value })) }) };
            assert.equal(url, '/inquire', 'Only inquiry requests are allowed; no invoice Send endpoint');
            const ids = JSON.parse(options.body); requests.push(ids);
            assert.deepEqual(ids, [id(1)]);
            assert.equal(elements.omidInquirySubmit.disabled, true);
            const result = requests.length === 1
                ? { ...records[0], InquiryFailed: true, ErrorStage: 'Inquiry', LastError: 'HTTP 500 — خطای ارتباط', InquiryMessage: 'استعلام ناموفق؛ دوباره بررسی کنید', LastInquiryResponseJson: '{"success":false,"message":"HTTP 500"}', LastInquiryUtc: '2026-12-30T10:00:00Z' }
                : { ...records[0], State: 'Accepted', CanInquire: false, InquiryFailed: false, LastError: 'ثبت موفق', InquiryMessage: 'تأیید شد', LastInquiryResponseJson: '{"status":"SUCCESS"}' };
            records[0] = result;
            return { ok: true, json: async () => ({ success: true, data: [result] }) };
        }
    };
    vm.createContext(context);
    const source = fs.readFileSync(path.join(__dirname, '../../TaxWebAppCore8/wwwroot/Content/MyJS/OmidInquiry.js'), 'utf8')
        .replace('    loadStores();', '    globalThis.testApi = {loadInvoices, inquireSelected, applyLocalFilters};\n    loadStores();');
    vm.runInContext(source, context);
    await context.testApi.loadInvoices();
    const rows = () => elements.omidInquiryRows.children;
    assert.equal(rows().length, 5);
    assert.deepEqual(rows().map(row => row.cells[0].children[0].disabled), [false, true, true, true, true]);
    assert.equal(rows()[2].cells[6].textContent, 'خطای نهایی <script>literal</script>');
    assert.equal(rows()[2].cells[6].children.length, 0, 'Error text is never interpreted as HTML');
    assert.match(rows()[3].cells[10].children[0].textContent, /استعلام انجام نشده/);
    const selectPending = () => { const checkbox = rows().find(row => row.dataset.invoiceId === id(1)).cells[0].children[0]; checkbox.checked = true; checkbox.listeners.change(); };
    selectPending(); await context.testApi.inquireSelected();
    assert.equal(rows()[0].cells[0].children[0].disabled, false, 'Communication failure remains eligible for inquiry retry');
    assert.match(rows()[0].cells[6].textContent, /HTTP 500/);
    assert.match(rows()[0].cells[10].children[0].textContent, /دوباره/);
    await context.testApi.loadInvoices();
    assert.match(rows()[0].cells[6].textContent, /HTTP 500/, 'Failure reason survives a fresh search');
    elements.cmdStat.value = 'InquiryError'; context.testApi.applyLocalFilters();
    assert.equal(rows().length, 1); assert.equal(rows()[0].dataset.invoiceId, id(1));
    selectPending(); await context.testApi.inquireSelected();
    assert.equal(requests.length, 2, 'The same failed inquiry is repeated without sending a new invoice');
    assert.match(rows()[0].cells[0].textContent, /فاکتوری/, 'A successful retry leaves the inquiry-error filter');
    elements.cmdStat.value = ''; context.testApi.applyLocalFilters();
    assert.equal(rows()[0].cells[0].children[0].disabled, true, 'Final approval disables another inquiry selection');
    console.log('PASS: pending visibility, reference validation, exact error cause, safe details, saved error reload, inquiry-error filter and successful retry without invoice resend.');
})().catch(error => { console.error(error); process.exitCode = 1; });
