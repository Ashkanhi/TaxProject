const fs = require('node:fs');
const vm = require('node:vm');
const assert = require('node:assert/strict');
const path = require('node:path');
const elements = new Map();
function $(selector) {
    if (!elements.has(selector)) {
        const element = { length: 1, value: '', text(value) { this.value = value; return this; } };
        for (const method of ['on', 'after', 'removeClass', 'addClass', 'css', 'stop', 'show', 'hide', 'empty', 'fadeOut']) element[method] = () => element;
        elements.set(selector, element);
    }
    return elements.get(selector);
}
const window = {};
const context = { window, jQuery: $, setTimeout: () => 1, clearTimeout() {} };
vm.runInNewContext(fs.readFileSync(path.join(__dirname, '../../TaxWebAppCore8/wwwroot/Content/MyJS/TaxOperationStatus.js'), 'utf8'), context);
const original = 'عملیات پایان یافت؛ ۰ فاکتور موفق و ۳ فاکتور ناموفق بود.\nخطای ریما: Connection validation failed 403 <script>alert(1)</script>';
window.TaxOperationStatus.fail('ارسال ناموفق', { message: original, total: 3, processed: 3, succeeded: 0, failed: 3 });
assert.equal(elements.get('#taxOperationStatusText').value, original, 'The service message reaches the panel as literal text without localization replacing it');
assert.match(elements.get('#taxOperationStatusCounts').value, /ناموفق: ۳/);
assert.match(window.TaxOperationStatus.localizeError('connection refused'), /ارتباط با سرویس برقرار نشد/, 'Technical errors still have a localized fallback');
console.log('PASS: Original Rima error, safe text display, failure counts, and technical error localization');

(async () => {
    const operationId = await window.TaxOperationStatus.begin(null, 'ارسال', 3);
    window.TaxOperationStatus.update('ارسال', { operationId, message: 'خطای ریما: خطای آخر', processed: 3, total: 3, failed: 3, completed: true });
    window.TaxOperationStatus.fail('ارسال با خطا پایان یافت', { operationId, message: original, total: 3, processed: 3, failed: 3 });
    assert.equal(elements.get('#taxOperationStatusText').value, original, 'HTTP summary preserves all errors after the final SignalR event');
    window.TaxOperationStatus.update('ارسال', { operationId, message: 'stale progress' });
    assert.equal(elements.get('#taxOperationStatusText').value, original, 'Late progress does not overwrite the final error');
    const nextOperation = await window.TaxOperationStatus.begin(null, 'جست‌وجو', 1);
    const nextText = elements.get('#taxOperationStatusText').value;
    window.TaxOperationStatus.fail('old error', { operationId, message: original });
    assert.equal(window.TaxOperationStatus.currentId(), nextOperation, 'Old errors cannot end a newer operation');
    assert.equal(elements.get('#taxOperationStatusText').value, nextText);
    console.log('PASS: HTTP/SignalR completion ordering and operation isolation');

    // Exercise the real grouped-send handler with an HTTP failure result.
    const document = {};
    const domReady = $;
    const jquery = selector => selector === document ? { ready() {} } : domReady(selector);
    jquery.post = async () => ({ success: false, message: original, res: { Count: 1 } });
    for (const script of ['SendInvoice.js', 'SendInvoice_old.js']) {
    const client = { console, window, document, $: jquery };
    vm.createContext(client);
    vm.runInContext(fs.readFileSync(path.join(__dirname, '../../TaxWebAppCore8/wwwroot/Content/MyJS', script), 'utf8'), client);
    let panelResult, refreshMode;
    client.TaxOperationStatus = { begin: async () => 'send-operation', fail: (_, result) => { panelResult = result; } };
    client.tblDoNotSend = { rows: () => ({ data: () => [{ fSendState: 1, InvoiceId: 'invoice-a', StoreID: 1, BookerWorkstationID: 1 }] }) };
    client.setButtonsDesible = () => {};
    client.OnchangeStat = () => {};
    client.getAllInvoiceList = mode => { refreshMode = mode; };
    await client.groupingSendForTaxWithParameter();
    assert.equal(panelResult.message, original, 'Grouped send displays backend service errors');
    assert.equal(panelResult.succeeded, 1);
    assert.equal(refreshMode, false, 'Rejected invoice descriptions reload without replacing the error panel');
    }
    console.log('PASS: Grouped send failure displays original details and refreshes invoice descriptions');
})().catch(error => { console.error(error); process.exitCode = 1; });
