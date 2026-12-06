const fs = require('fs');
const vm = require('vm');
const assert = require('assert');
class Element {
    constructor(tag = 'div') { this.tagName = tag; this.children = []; this.dataset = {}; this.style = {}; this.listeners = {}; this.value = ''; this.selectedOptions = []; this.textContent = ''; }
    appendChild(x) { this.children.push(x); return x; }
    append(...xs) { xs.forEach(x => this.appendChild(x)); }
    replaceChildren(...xs) { this.children = xs; }
    get cells() { return this.children; }
    setAttribute() {}
    addEventListener(name, fn) { this.listeners[name] = fn; }
    querySelector(tag) { return this.children.find(x => x.tagName === tag); }
}
const ids = ['omidInquiryPage','txtFromDate','txtToDate','cmdStat','cmbStores','btnSearchInq','omidInquirySubmit',
 'btnExportExcelInq','btnCheckConnection1','omidInquirySelectAll','omidInquiryRows','omidInquiryStatus','frmSearch'];
const elements = Object.fromEntries(ids.map(x => [x, new Element()]));
elements.omidInquiryPage.dataset = {listUrl:'/list', inquiryUrl:'/enqueue', statusUrl:'/status', storesUrl:'/stores'};
elements.txtFromDate.value = '1405/07/01'; elements.txtToDate.value = '1405/08/01';
const invoiceId = 'e5034264-bff6-4b15-a692-31e7c5861deb';
const requestId = '006135e5-f7aa-4f0f-93e8-6b35cd5ffa7b';
let phase = null, state = 'Pending', raw = null, selectedPost = null;
let groupedInvoices = null;
const context = { console, Intl, URL, Set, Map, Date, JSON, Blob, setTimeout: () => 1, clearTimeout: () => {},
    window: {location:{origin:'http://localhost'}},
    document: {getElementById: id => elements[id] || null, createElement: tag => new Element(tag)},
    $: () => ({on: () => {}}), OmidStoreFilter:{init: () => {}},
    fetch: async (url, options) => {
        let data;
        if (String(url).startsWith('http://localhost/list')) data = {success:true,data:groupedInvoices || [{InvoiceId:invoiceId,RequestId:requestId,InvoiceNumber:'1001',State:state}]};
        else if (url === '/stores') data = {success:true,data:[]};
        else if (url === '/enqueue') { selectedPost = JSON.parse(options.body); phase='Queued'; data={success:true,queuedCount:1}; }
        else if (url === '/status') data={success:true,data:groupedInvoices || [{InvoiceId:invoiceId,RequestId:requestId,State:state,InquiryPhase:phase,
            LastError: state==='Failed' ? 'truncated json' : null,
            LastInquiryUtc:raw ? '2026-11-02T12:00:00' : null,LastInquiryResponseJson:raw}]};
        else throw Error('Unexpected request: '+url);
        return {ok:true,json:async()=>data};
    }
};
vm.createContext(context);
let source = fs.readFileSync('TaxWebAppCore8/wwwroot/Content/MyJS/OmidInquiry.js','utf8');
source=source.replace('    loadStores();','    globalThis.testApi = {loadInvoices, inquireSelected, refreshInquiryStatuses};\n    loadStores();');
vm.runInContext(source,context);
(async()=>{
    await context.testApi.loadInvoices();
    let row=elements.omidInquiryRows.children[0];
    assert.equal(row.cells.length,13);
    const checkbox=row.cells[0].children[0]; checkbox.checked=true; checkbox.listeners.change();
    await context.testApi.inquireSelected();
    assert.deepEqual(selectedPost,[invoiceId]);
    assert.equal(elements.btnSearchInq.disabled,false,'search remains available in background');
    assert.equal(elements.btnExportExcelInq.disabled,false,'export remains available in background');
    row=elements.omidInquiryRows.children[0];
    assert.match(row.cells[10].children[0].textContent,/در صف/);
    assert.equal(row.cells[0].children[0].disabled,true,'active row cannot be queued twice');
    phase='Finished'; state='Failed';
    raw=JSON.stringify({success:true,data:[{requestId:requestId,invoiceStatus:'FAILED',inquiryResultModel:{data:{error:[{message:'خطای آزمایشی <script>alert(1)</script>'}]}}}]});
    await context.testApi.refreshInquiryStatuses();
    assert.match(row.cells[10].children[0].textContent,/خطای آزمایشی/,'full error is read from response, not truncated LastError');
    assert.equal(row.cells[10].children[0].children.length,0,'error is text, not HTML');
    const details=row.cells[10].children[2]; details.open=true;
    await context.testApi.refreshInquiryStatuses();
    assert.equal(row.cells[10].children[2],details,'unchanged polling preserves expanded details');
    phase=null; await context.testApi.refreshInquiryStatuses();
    assert.equal(row.cells[0].children[0].disabled,false,'completed row can be selected again');

    const requestB = '106135e5-f7aa-4f0f-93e8-6b35cd5ffa7b';
    const requestC = '206135e5-f7aa-4f0f-93e8-6b35cd5ffa7b';
    const groupRaw = JSON.stringify({success:true,data:[
        {requestId:requestB,invoiceStatus:'FAILED',inquiryResultModel:{data:{error:[{message:'خطای اختصاصی دوم'}]}}},
        {requestId:requestC,invoiceStatus:'SUCCESS',inquiryResultModel:{data:{success:true}}},
        {requestId:requestId.toUpperCase(),invoiceStatus:'FAILED',inquiryResultModel:{data:{error:[{message:'خطای اختصاصی اول'}]}}}
    ]});
    groupedInvoices = [requestId,requestB,requestC].map((id,index) => ({
        InvoiceId: [invoiceId,'invoice-second','invoice-third'][index], RequestId:id,
        InvoiceNumber:String(1001+index), State:index===2 ? 'Accepted' : 'Failed',
        LastError:'خطای معتبر ذخیره‌شده برای فاکتور '+index,
        LastInquiryUtc:'2026-12-06T06:30:35',LastInquiryResponseJson:groupRaw
    }));
    await context.testApi.loadInvoices();
    const first = elements.omidInquiryRows.children.find(x=>x.dataset.invoiceId===invoiceId);
    const second = elements.omidInquiryRows.children.find(x=>x.dataset.invoiceId==='invoice-second');
    const third = elements.omidInquiryRows.children.find(x=>x.dataset.invoiceId==='invoice-third');
    assert.match(first.cells[10].children[0].textContent,/خطای اختصاصی اول/);
    assert.doesNotMatch(first.cells[10].children[0].textContent,/خطای اختصاصی دوم/);
    assert.match(second.cells[10].children[0].textContent,/خطای اختصاصی دوم/);
    assert.match(third.cells[10].children[0].textContent,/تأیید شد/);
    groupedInvoices[0].LastInquiryResponseJson = JSON.stringify({success:true,data:[
        {requestId:requestB,inquiryResultModel:{data:{error:[{message:'خطای متعلق به فاکتور دیگر'}]}}}
    ]});
    await context.testApi.refreshInquiryStatuses();
    assert.doesNotMatch(first.cells[10].children[0].textContent,/متعلق به فاکتور دیگر/,'foreign response never labels this row');
    assert.match(first.cells[10].children[0].textContent,/خطای معتبر ذخیره‌شده/,'missing own response falls back to this invoice saved error');
    console.log('PASS: background enqueue, unlocked search/export, row polling, safe error rendering and inline details');
    console.log('PASS: three mixed out-of-order results are displayed against their own requestId and InvoiceId');
})().catch(error=>{console.error(error);process.exitCode=1;});
