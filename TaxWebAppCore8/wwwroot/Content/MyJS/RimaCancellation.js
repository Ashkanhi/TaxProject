(function () {
    'use strict';
    var page = document.getElementById('rimaCancellationPage');
    if (!page) return;
    var busy = false, selected = null, currentRows = [], searchVersion = 0, historyVersion = 0;
    var labels = { Sending: 'در حال ارسال / نیازمند بررسی', Pending: 'در انتظار نتیجه', Accepted: 'ابطال تأییدشده',
        Rejected: 'ابطال ردشده', Unknown: 'نتیجه نامشخص', PreparationFailed: 'آماده‌سازی ناموفق' };
    function element(tag, value, className) {
        var node = document.createElement(tag);
        if (value !== undefined && value !== null) node.textContent = String(value);
        if (className) node.className = className;
        return node;
    }
    function byId(id) { return document.getElementById(id); }
    function message(text, failed) {
        var node = byId('cancelMessage');
        node.textContent = text;
        node.className = failed ? 'text-danger' : 'text-info';
    }
    function lock(value) {
        busy = value;
        page.querySelectorAll('button').forEach(function (button) { button.disabled = value; });
    }
    async function request(url, body) {
        var options = { credentials: 'same-origin', headers: { Accept: 'application/json' } };
        if (body !== undefined) {
            options.method = 'POST';
            options.headers['Content-Type'] = 'application/json';
            options.headers.RequestVerificationToken = page.querySelector('input[name="__RequestVerificationToken"]').value;
            options.body = JSON.stringify(body);
        }
        var response = await fetch(url, options);
        var result;
        try { result = await response.json(); } catch (_) { throw new Error('پاسخ قابل پردازش دریافت نشد؛ فهرست و سابقه را تازه‌سازی کنید.'); }
        if (!response.ok) throw new Error(result.message || 'عملیات کامل نشد؛ سابقه را بررسی کنید.');
        return result;
    }
    function action(text, handler, className) {
        var button = element('button', text, 'btn btn-sm ' + (className || 'btn-default'));
        button.type = 'button'; button.disabled = busy; button.addEventListener('click', handler);
        return button;
    }
    function draw(rows) {
        var body = byId('cancelRows'); body.replaceChildren();
        if (!rows.length) {
            var empty = element('td', 'صورتحساب تأییدشده با شماره مالیاتی معتبر در این بازه پیدا نشد.');
            empty.colSpan = 8; var tr = element('tr'); tr.appendChild(empty); body.appendChild(tr); return;
        }
        rows.forEach(function (row) {
            var tr = element('tr');
            [row.invoiceNumber, row.invoiceDate, row.storeName, row.customerName, Number(row.netPrice).toLocaleString('fa-IR'), row.fTaxID,
                row.cancellation ? labels[row.cancellation.state] || row.cancellation.state : 'درخواستی ثبت نشده'].forEach(function (value, index) {
                tr.appendChild(element('td', value, index === 5 ? 'tax-id' : ''));
            });
            var operations = element('td');
            if (row.canCancel) operations.appendChild(action('ابطال', function () {
                if (busy) return;
                selected = row;
                byId('cancelConfirmDetail').textContent = 'فاکتور ' + row.invoiceNumber + '، فروشگاه ' + row.storeName +
                    '، خریدار ' + (row.customerName || '—') + '، مبلغ خالص ' + Number(row.netPrice).toLocaleString('fa-IR') +
                    '، تاریخ ' + row.invoiceDate + '، مرجع ' + row.fTaxID;
                window.jQuery('#cancelConfirm').modal('show');
            }, 'btn-danger'));
            if (row.cancellation && row.cancellation.canInquire)
                operations.appendChild(action('استعلام ابطال', function () { inquire(row); }, 'btn-primary'));
            operations.appendChild(action('سابقه', function () { history(row).catch(showError); }));
            tr.appendChild(operations); body.appendChild(tr);
        });
    }
    function showError(error) { message(error.message || 'ارتباط قطع شد؛ سابقه را پیش از ارسال مجدد بررسی کنید.', true); }
    async function load() {
        var version = ++searchVersion;
        var query = new URLSearchParams({ fromDate: byId('cancelFrom').value, toDate: byId('cancelTo').value,
            storeId: byId('cancelStore').value, number: byId('cancelNumber').value });
        var result = await request(page.dataset.listUrl + '?' + query);
        if (version !== searchVersion) return;
        currentRows = result.data;
        draw(currentRows);
    }
    async function history(row) {
        var version = ++historyVersion;
        var result = await request(page.dataset.historyUrl + '?invoiceId=' + encodeURIComponent(row.invoiceId));
        if (version !== historyVersion) return;
        byId('cancelHistoryPanel').hidden = false;
        byId('cancelHistoryTitle').textContent = 'سابقه ابطال فاکتور ' + row.invoiceNumber;
        var container = byId('cancelHistory'); container.replaceChildren();
        if (!result.data.length) container.appendChild(element('p', 'سابقه‌ای ثبت نشده است.'));
        result.data.forEach(function (item) {
            var record = item.cancellation, article = element('article');
            article.appendChild(element('h3', labels[record.state] || record.state));
            article.appendChild(element('p', record.message));
            article.appendChild(element('p', 'سریال ابطال: ' + record.serial + ' | شماره پیگیری: ' + (record.trackingId || 'دریافت نشده')));
            item.events.forEach(function (event) {
                var details = element('details');
                details.appendChild(element('summary', new Date(event.createdUtc).toLocaleString('fa-IR') + ' — ' +
                    (event.operation === 'Inquiry' ? 'استعلام' : event.operation === 'Reserve' ? 'ثبت درخواست' : 'ارسال') + ' — ' + event.message));
                if (event.responseJson) details.appendChild(element('pre', event.responseJson));
                article.appendChild(details);
            });
            if (record.canInquire) article.appendChild(action('استعلام این درخواست', function () {
                inquire(Object.assign({}, row, { cancellation: record }));
            }, 'btn-primary'));
            container.appendChild(article);
        });
    }
    async function inquire(row) {
        if (busy) return;
        lock(true); message('در حال استعلام نتیجه ابطال…');
        try {
            var result = await request(page.dataset.inquireUrl, row.cancellation.id);
            message(result.data.message, result.data.state === 'Rejected' || result.data.state === 'Unknown');
            await load(); await history(row);
        } catch (error) { showError(error); }
        finally { lock(false); }
    }
    byId('cancellationSearch').addEventListener('submit', async function (event) {
        event.preventDefault(); if (busy) return;
        lock(true); message('در حال دریافت فهرست…');
        try { await load(); message('فهرست تازه‌سازی شد.'); } catch (error) { showError(error); }
        finally { lock(false); }
    });
    byId('cancelConfirmSend').addEventListener('click', async function () {
        if (busy || !selected) return;
        var row = selected; selected = null; lock(true);
        window.jQuery('#cancelConfirm').modal('hide');
        message('در حال ارسال ابطال؛ تا دریافت نتیجه صبر کنید…');
        try {
            var result = await request(page.dataset.sendUrl, { invoiceId: row.invoiceId, originalTaxId: row.fTaxID });
            message(result.data.message, result.data.state !== 'Pending');
        } catch (error) { showError(error); }
        finally {
            try { await load(); await history(row); } catch (error) { showError(error); }
            lock(false);
        }
    });
    request(page.dataset.storesUrl).then(function (result) {
        (result.data || []).forEach(function (store) {
            var option = element('option', store.name || store.Name);
            option.value = store.storeID === undefined ? store.StoreID : store.storeID;
            byId('cancelStore').appendChild(option);
        });
    }).catch(showError);
    var menu = byId('menu-rima-cancellation');
    if (menu) { document.querySelectorAll('.sidebar-menu li.active').forEach(function (node) { node.classList.remove('active'); }); menu.classList.add('active'); }
}());
