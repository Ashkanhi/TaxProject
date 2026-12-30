const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const assert = require('node:assert/strict');
class Element {
    constructor(tag = 'div') { this.tag = tag; this.children = []; this.events = {}; this.dataset = {}; this.value = ''; this.disabled = false; this.hidden = false; this.textContent = ''; this.className = ''; }
    appendChild(child) { this.children.push(child); return child; }
    replaceChildren() { this.children = []; }
    addEventListener(name, fn) { this.events[name] = fn; }
    setAttribute() {}
    focus() {}
    select() {}
    scrollIntoView() {}
    querySelectorAll(tag) { return this.children.flatMap(child => [...(child.tag === tag ? [child] : []), ...child.querySelectorAll(tag)]); }
}
const names = ['databaseInstallation','customerSettingsForm','setting-SalesDatabaseName','settingsEditTab','settingsInstallTab',
    'installationStatus','installationRows','installationRefresh','installationRequired','installationAll','installationScriptPanel',
    'installationSql','installationScriptMessage','installationSearch','installationFilter','installationCopy','installationDownload','installationScriptTitle'];
const ids = Object.fromEntries(names.map(name => [name, new Element()]));
const version = { value: 'v1' }, token = { value: 'fixture-csrf' }, submit = new Element('button');
ids.customerSettingsForm.querySelector = selector => selector.includes('Version') ? version : selector.includes('__RequestVerificationToken') ? token : submit;
ids.databaseInstallation.dataset = { checkUrl: '/check', scriptUrl: '/script', installUrl: '/install' };
ids['setting-SalesDatabaseName'].value = 'SalesA'; ids.installationFilter.value = 'all';
const item = (Name, options = {}) => ({ Name, Kind: 'U', Description: '<img src=x onerror=alert(1)>', Required: true, External: false,
    Exists: true, Ready: true, HasScript: true, ColumnMismatch: false, ActualColumnCount: 11, ExpectedColumnCount: 11, Errors: [], Warnings: [], ...options });
const bad = item('TaxHistory', { Ready: false, ColumnMismatch: true, ActualColumnCount: 12, Errors: ['extra column'] });
const missing = item('Uv_CalcTaxpayer_Detail', { Kind: 'V', Exists: false, Ready: false, ActualColumnCount: null, ExpectedColumnCount: 19 });
const external = item('sales:SaleInvoice', { External: true, HasScript: false });
const plan = { Version: 'v1', SavedSalesDatabaseName: 'SalesA', SalesDatabaseName: 'SalesA', TargetDatabaseName: 'TaxA', SafeTarget: true, Items: [bad, missing, external] };
const calls = []; let resolveInstall, failAfterCommit = false, createdCount = 0;
const response = body => ({ ok: true, headers: { get: () => 'application/json' }, json: async () => body });
const fetch = async (url, options) => {
    calls.push({ url: String(url), options });
    if (String(url) === '/check') return response(plan);
    if (String(url) === '/install') {
        await new Promise(resolve => { resolveInstall = resolve; });
        const selected = plan.Items.find(x => x.Name === options.body.get('name'));
        const existed = selected.Exists;
        if (!existed) { createdCount++; selected.Exists = true; selected.Ready = true; selected.ActualColumnCount = selected.ExpectedColumnCount; }
        if (failAfterCommit) { failAfterCommit = false; throw new Error('network timeout'); }
        return response({ Message: existed ? 'از قبل وجود دارد' : 'نصب شد', AlreadyExists: existed, Item: selected, CreatedObjects: existed ? [] : [selected.Name] });
    }
    if (String(url).includes('/script')) return response({ Sql: '-- fixture SQL' });
    throw new Error('Unexpected request');
};
vm.runInNewContext(fs.readFileSync(path.join(__dirname, '../../TaxWebAppCore8/wwwroot/Content/MyJS/DatabaseInstallation.js'), 'utf8'), {
    document: { getElementById: name => ids[name], createElement: tag => new Element(tag) },
    window: { addEventListener() {}, location: { origin: 'http://localhost' } }, navigator: { clipboard: { writeText: async () => {} } },
    fetch, URL, FormData, AbortController, console
});
const tick = () => new Promise(resolve => setImmediate(resolve));
const row = name => ids.installationRows.children.find(x => x.dataset.name === name.toLowerCase());
const install = name => row(name).querySelectorAll('button').find(x => x.textContent === 'نصب');
(async () => {
    await ids.installationRefresh.events.click();
    assert.match(row('TaxHistory').className, /installation-column-mismatch/, 'column mismatch has red row class');
    assert.equal(row('TaxHistory').children[3].textContent, '12 / 11', 'actual and expected column counts are displayed');
    assert.match(row('TaxHistory').children[2].textContent, /از قبل وجود دارد/);
    assert.equal(row('TaxHistory').children[5].children.length, 0, 'descriptions are rendered as text');
    assert.equal(row('sales:SaleInvoice').querySelectorAll('button').length, 0, 'sales dependencies have no install button');
    const working = install(missing.Name).events.click(); await tick();
    assert.equal(submit.disabled, true, 'settings save is disabled during an install');
    await install(missing.Name).events.click();
    assert.equal(calls.filter(x => x.url === '/install').length, 1, 'double clicks do not submit twice');
    const posted = calls.find(x => x.url === '/install');
    assert.equal(posted.options.method, 'POST');
    assert.deepEqual([...posted.options.body.keys()].sort(), ['__RequestVerificationToken','name','version']);
    assert.equal(posted.options.body.get('__RequestVerificationToken'), 'fixture-csrf');
    resolveInstall(); await working;
    assert.equal(submit.disabled, false);
    assert.equal(row(missing.Name).children[3].textContent, '19 / 19');
    assert.match(row(missing.Name).children[2].textContent, /نصب شد/);
    const exists = install(bad.Name).events.click(); await tick(); resolveInstall(); await exists;
    assert.match(ids.installationStatus.textContent, /از قبل وجود دارد/);
    assert.match(row(bad.Name).className, /installation-column-mismatch/, 'existing schema is not silently repaired');
    missing.ExpectedSqlVersion = '2.0.0'; missing.InstalledSqlVersion = '1.0.0'; missing.SqlVersionStatus = 'Older'; missing.Ready = false;
    await ids.installationRefresh.events.click();
    assert.match(row(missing.Name).children[4].textContent, /1\.0\.0 \/ 2\.0\.0.*قدیمی/);
    assert.equal(row(missing.Name).children[4].className, 'installation-version-old');
    missing.InstalledSqlVersion = '2.0.0'; missing.SqlVersionStatus = 'Current'; missing.Ready = true;
    await ids.installationRefresh.events.click();
    assert.match(row(missing.Name).children[4].textContent, /آخرین نسخه/);
    missing.Exists = false; missing.Ready = false; await ids.installationRefresh.events.click(); failAfterCommit = true;
    const lostResponse = install(missing.Name).events.click(); await tick(); resolveInstall(); await lostResponse;
    assert.equal(missing.Exists, true, 'status is rechecked after a lost response');
    const count = createdCount;
    const retry = install(missing.Name).events.click(); await tick(); resolveInstall(); await retry;
    assert.equal(createdCount, count, 'retry observes the existing object instead of creating it again');
    ids['setting-SalesDatabaseName'].value = 'SalesB'; ids['setting-SalesDatabaseName'].events.input();
    const before = calls.length; await install(missing.Name).events.click();
    assert.equal(calls.length, before, 'unsaved source name cannot initiate an install');
    const css = fs.readFileSync(path.join(__dirname, '../../TaxWebAppCore8/wwwroot/Content/CustomerSettings.css'), 'utf8');
    assert.match(css, /installation-column-mismatch td\{background:#fff0f0/);
    console.log('PASS: installation UI counts, red mismatches, CSRF, read-only sales rows, duplicate clicks and retry recovery.');
})().catch(error => { console.error(error); process.exitCode = 1; });
