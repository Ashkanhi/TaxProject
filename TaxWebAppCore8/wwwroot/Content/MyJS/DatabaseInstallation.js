(function () {
    'use strict';
    const panel = document.getElementById('databaseInstallation');
    if (!panel) return;
    const form = document.getElementById('customerSettingsForm');
    const source = document.getElementById('setting-SalesDatabaseName');
    const editTab = document.getElementById('settingsEditTab');
    const installTab = document.getElementById('settingsInstallTab');
    const status = document.getElementById('installationStatus');
    const rows = document.getElementById('installationRows');
    const refresh = document.getElementById('installationRefresh');
    const required = document.getElementById('installationRequired');
    const all = document.getElementById('installationAll');
    const scriptPanel = document.getElementById('installationScriptPanel');
    const sql = document.getElementById('installationSql');
    const scriptMessage = document.getElementById('installationScriptMessage');
    let plan = null;
    let revision = 0;
    let busy = false;
    let request;
    let installing = false;
    const installedHere = new Set();
    const kind = { U: 'جدول', V: 'ویو', P: 'SP', SO: 'شماره‌گذار', FN: 'تابع', FS: 'تابع' };

    function tab(installation) {
        form.hidden = installation;
        panel.hidden = !installation;
        editTab.setAttribute('aria-selected', String(!installation));
        installTab.setAttribute('aria-selected', String(installation));
        editTab.tabIndex = installation ? -1 : 0;
        installTab.tabIndex = installation ? 0 : -1;
    }
    editTab.addEventListener('click', () => tab(false));
    installTab.addEventListener('click', () => tab(true));
    for (const button of [editTab, installTab]) button.addEventListener('keydown', event => {
        if (['ArrowLeft', 'ArrowRight', 'Home', 'End'].includes(event.key)) {
            event.preventDefault();
            const installation = event.key === 'End' || event.key !== 'Home' && button === editTab;
            tab(installation); (installation ? installTab : editTab).focus();
        }
    });
    function validPlan() {
        return plan && source.value.trim() === plan.SavedSalesDatabaseName && form.querySelector('[name="Version"]').value === plan.Version;
    }
    function buttons() {
        const enabled = validPlan() && plan.SafeTarget && !busy;
        required.disabled = !enabled; all.disabled = !enabled;
        rows.querySelectorAll('button').forEach(button => { button.disabled = !enabled; });
        refresh.disabled = busy;
        form.querySelector('button[type="submit"]').disabled = installing;
    }
    function invalidate() {
        revision++;
        if (request) request.abort();
        scriptPanel.hidden = true;
        if (plan && !validPlan()) status.textContent = 'نام باران تغییر کرده است. ابتدا تنظیمات را ذخیره و سپس وضعیت نصب را دوباره بررسی کنید.';
        buttons();
    }
    source.addEventListener('input', invalidate);
    window.addEventListener('pageshow', () => { plan = null; scriptPanel.hidden = true; buttons(); });

    async function json(url, signal, options) {
        const response = await fetch(url, { credentials: 'same-origin', cache: 'no-store', signal, ...options });
        if (!(response.headers.get('content-type') || '').includes('application/json')) throw new Error('پاسخ معتبر دریافت نشد؛ ورود به ابزارهای سیستم را بررسی کنید.');
        const body = await response.json();
        if (!response.ok) throw new Error(body.Message || 'درخواست انجام نشد.');
        return body;
    }
    function cell(tr, text, className) {
        const td = document.createElement('td'); td.textContent = text;
        if (className) td.className = className;
        tr.appendChild(td); return td;
    }
    function render() {
        rows.replaceChildren();
        for (const item of plan.Items) {
            const tr = document.createElement('tr');
            tr.dataset.name = item.Name.toLowerCase(); tr.dataset.required = String(item.Required);
            tr.dataset.ready = String(item.Ready); tr.dataset.external = String(item.External);
            if (item.ColumnMismatch) tr.className = 'installation-column-mismatch';
            else if (item.Exists && !item.Ready) tr.className = 'installation-needs-review';
            cell(tr, item.Name, 'installation-object');
            cell(tr, (kind[item.Kind] || item.Kind) + ' / ' + (item.External ? 'باران، فقط خواندن' : item.Required ? 'مودیان، لازم' : 'مودیان، اختیاری / سازگاری'));
            const state = item.Exists ? (installedHere.has(item.Name) ? 'نصب شد' : 'از قبل وجود دارد') : 'نصب نشده';
            cell(tr, state + (item.ColumnMismatch ? '؛ اختلاف ستون‌ها' : item.Exists && !item.Ready ? '؛ نیازمند بررسی' : ''), item.Ready ? 'installation-ready' : 'installation-missing');
            const count = value => Number.isInteger(value) ? String(value) : '—';
            cell(tr, item.ExpectedColumnCount == null ? '—' : count(item.ActualColumnCount) + ' / ' + count(item.ExpectedColumnCount), 'installation-column-count');
            const versionLabels = { Current: 'آخرین نسخه', Older: 'قدیمی؛ نیازمند به‌روزرسانی', Newer: 'جدیدتر از برنامه', Unversioned: 'نسخه ثبت نشده', Missing: 'نصب نشده', Unknown: 'نسخه نامعتبر' };
            cell(tr, item.ExpectedSqlVersion
                ? (item.InstalledSqlVersion || '—') + ' / ' + item.ExpectedSqlVersion + ' — ' + (versionLabels[item.SqlVersionStatus] || 'نیازمند بررسی')
                : '—', item.ExpectedSqlVersion && item.SqlVersionStatus !== 'Current' ? 'installation-version-old' : 'installation-ready');
            cell(tr, [item.Description, ...item.Errors, ...item.Warnings].filter(Boolean).join(' — '));
            const action = cell(tr, '');
            if (item.HasScript) {
                const install = document.createElement('button'); install.type = 'button'; install.className = 'btn btn-primary installation-create';
                install.textContent = 'نصب'; install.dataset.installName = item.Name;
                install.addEventListener('click', () => installEntity(item.Name)); action.appendChild(install);
                const button = document.createElement('button'); button.type = 'button'; button.className = 'btn btn-default';
                button.textContent = 'مشاهده اسکریپت'; button.addEventListener('click', () => showScript(item.Name, false)); action.appendChild(button);
            } else action.textContent = 'فقط بررسی در باران؛ نصب ندارد';
            rows.appendChild(tr);
        }
        const installed = plan.Items.filter(item => !item.External && item.Ready).length;
        const local = plan.Items.filter(item => !item.External).length;
        const warnings = plan.Items.reduce((n, item) => n + item.Warnings.length, 0);
        status.textContent = `مقصد: ${plan.TargetDatabaseName} | مبدأ باران: ${plan.SalesDatabaseName} | ساختار آماده: ${installed} از ${local} | هشدار داده: ${warnings}`;
        if (!plan.SafeTarget) status.textContent += ' — مقصد فعلی شامل جدول‌های فروش است؛ اسکریپت مستقل در آن قابل اجرا نیست. اتصال مودیان را اصلاح کنید.';
        buttons();
        filter();
    }
    function filter() {
        const query = document.getElementById('installationSearch').value.trim().toLowerCase();
        const selected = document.getElementById('installationFilter').value;
        rows.querySelectorAll('tr').forEach(row => {
            row.hidden = !row.dataset.name.includes(query) || selected === 'required' && row.dataset.required !== 'true' ||
                selected === 'missing' && row.dataset.ready === 'true' || selected === 'local' && row.dataset.external === 'true' ||
                selected === 'sales' && row.dataset.external !== 'true';
        });
    }
    document.getElementById('installationSearch').addEventListener('input', filter);
    document.getElementById('installationFilter').addEventListener('change', filter);
    refresh.addEventListener('click', async () => {
        const current = ++revision;
        busy = true; plan = null; scriptPanel.hidden = true; buttons();
        status.textContent = 'در حال بررسی ساختار مودیان و دسترسی خواندن باران…';
        request = new AbortController();
        try {
            const body = await json(panel.dataset.checkUrl, request.signal);
            if (current !== revision) return;
            plan = body; render();
            if (!validPlan()) status.textContent += ' — تنظیمات فرم با مقادیر ذخیره‌شده یکسان نیست؛ ابتدا ذخیره کنید.';
        } catch (error) {
            if (current === revision) { status.textContent = error.message; rows.replaceChildren(); }
        } finally { busy = false; request = null; buttons(); }
    });
    async function installEntity(name) {
        if (!validPlan() || !plan.SafeTarget || busy) return;
        const current = ++revision;
        busy = true; installing = true; buttons(); scriptPanel.hidden = true;
        status.textContent = 'در حال بررسی و نصب ' + name + '…';
        const data = new FormData();
        data.set('name', name); data.set('version', plan.Version);
        data.set('__RequestVerificationToken', form.querySelector('[name="__RequestVerificationToken"]').value);
        let message = '';
        try {
            const result = await json(panel.dataset.installUrl, undefined, { method: 'POST', body: data });
            for (const created of result.CreatedObjects) installedHere.add(created);
            message = result.Message;
        } catch (error) { message = error.message; }
        try {
            // Re-read after success or failure: an interrupted response may have
            // committed, and the next click must discover the existing object.
            const checked = await json(panel.dataset.checkUrl);
            if (current === revision) { plan = checked; render(); status.textContent += ' — ' + message; }
        } catch (error) {
            if (current === revision) { plan = null; status.textContent = message + ' — ' + error.message; }
        } finally {
            busy = false; installing = false; buttons();
            if (current !== revision) status.textContent = message + ' — تنظیمات فرم تغییر کرده است؛ پیش از نصب بعدی وضعیت را دوباره بررسی کنید.';
        }
    }
    async function showScript(name, requiredOnly) {
        if (!validPlan() || busy) return;
        const current = ++revision;
        busy = true; buttons(); scriptPanel.hidden = true;
        const url = new URL(panel.dataset.scriptUrl, window.location.origin);
        url.searchParams.set('version', plan.Version);
        url.searchParams.set('requiredOnly', String(requiredOnly));
        if (name) url.searchParams.set('name', name);
        try {
            const body = await json(url);
            if (current !== revision || !validPlan()) return;
            sql.value = body.Sql;
            document.getElementById('installationScriptTitle').textContent = name || (requiredOnly ? 'نصب موجودیت‌های لازم و وابستگی‌ها' : 'نصب همه موارد و سازگاری قدیمی');
            url.searchParams.set('download', 'true'); document.getElementById('installationDownload').href = url.toString();
            scriptMessage.textContent = ''; scriptPanel.hidden = false;
            scriptPanel.scrollIntoView({ behavior: 'smooth', block: 'start' });
        } catch (error) { if (current === revision) status.textContent = error.message; }
        finally { busy = false; buttons(); }
    }
    required.addEventListener('click', () => showScript(null, true));
    all.addEventListener('click', () => showScript(null, false));
    document.getElementById('installationCopy').addEventListener('click', async () => {
        try { await navigator.clipboard.writeText(sql.value); scriptMessage.textContent = 'اسکریپت کپی شد.'; }
        catch { sql.focus(); sql.select(); scriptMessage.textContent = 'متن انتخاب شد؛ با Ctrl+C کپی کنید.'; }
    });
    tab(false); buttons();
}());
