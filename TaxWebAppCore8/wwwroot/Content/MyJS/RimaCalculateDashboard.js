(() => {
    'use strict';

    const root = document.getElementById('newtaxDashboard');
    if (!root) return;

    const byId = id => document.getElementById(id);
    const number = new Intl.NumberFormat('fa-IR');
    const groups = [
        { key: 'Unsent', state: 1, label: 'ارسال نشده', color: '#287ac0' },
        { key: 'Pending', state: 2, label: 'در انتظار استعلام', color: '#a86b12' },
        { key: 'Accepted', state: 4, label: 'تأییدشده', color: '#17805f' },
        { key: 'Failed', state: 3, label: 'ارسال‌شده با خطا', color: '#c34857' },
        { key: 'Other', state: 5, label: 'سایر وضعیت‌ها', color: '#718096' }
    ];
    const states = new Map(groups.filter(group => group.state)
        .map(group => [group.state, group]));
    let detailTable;
    let activeState = null;
    let detailRequest = 0;
    let detailRows = [];
    let retrying = false;
    const selected = new Set();
    const canSend = () => activeState === 1 || activeState === 3;
    const invoiceKey = row => String(row.InvoiceID || '').toLowerCase();

    function sampleSummary() {
        const data = {
            Unsent: 32,
            Pending: 46,
            Failed: 19,
            Accepted: 910,
            Other: 8,
            CheckedAt: new Date().toISOString()
        };
        data.Total = data.Unsent + data.Pending + data.Failed + data.Accepted + data.Other;
        return data;
    }

    function sampleInvoices(state) {
        const group = states.get(state);
        const count = sampleSummary()[group.key];
        const storeNames = ['شعبه مرکزی', 'شعبه شمال', 'شعبه بازار', 'شعبه غرب'];
        const customers = ['فروشگاه نمونه آریا', 'شرکت نمونه پارس', 'بازرگانی سپهر', 'تولیدی نمونه'];
        const captions = state === 3
            ? ['خطای ساختاری صورتحساب آزمایشی', 'اطلاعات نمونه نیازمند اصلاح', 'خطای اعتبارسنجی آزمایشی']
            : state === 5
                ? ['وضعیت آزمایشی خارج از دسته‌های اصلی', 'وضعیت نامشخص نمونه']
                : [''];

        return Array.from({ length: count }, (_, index) => {
            const sequence = String(index + 1).padStart(4, '0');
            const day = String(index % 28 + 1).padStart(2, '0');
            return {
                RealInvoiceNumber: 'آزمایشی-' + String(state) + '-' + sequence,
                StoreName: storeNames[index % storeNames.length],
                CustomerName: customers[index % customers.length],
                PersianCreateDate: '۱۴۰۵/۰۸/' + day,
                NetPrice: (1250000 + (index % 37) * 175000) * (index % 4 + 1),
                TotalTax: Math.round((1250000 + (index % 37) * 175000) * 0.1),
                InvoiceID: 'TEST-' + String(state) + '-' + sequence,
                StoreID: 9000 + index % storeNames.length,
                BookerWorkstationID: 9900 + index % 3,
                Status: state === 5 ? 9 : state,
                ReferenceNumber: state === 2 || state === 4
                    ? 'TEST-REF-' + String(state) + '-' + sequence : '',
                Caption: captions[index % captions.length]
            };
        });
    }

    function updateSelection() {
        const actions = byId('dashboardSendActions');
        const selectAll = byId('dashboardSelectAll');
        const send = byId('dashboardSendSelected');
        const pageSelect = byId('dashboardSelectPage');

        actions.hidden = !canSend();
        byId('dashboardSelectedCount').textContent = number.format(selected.size);
        send.disabled = retrying || !canSend() || selected.size === 0;
        send.innerHTML = '<i class="fa fa-paper-plane-o" aria-hidden="true"></i> ' +
            (activeState === 3 ? 'ارسال مجدد' : 'ارسال انتخاب‌شده‌ها');
        selectAll.disabled = retrying || !canSend() || detailRows.length === 0;
        selectAll.innerHTML = '<i class="fa fa-check-square-o" aria-hidden="true"></i> ' +
            (selected.size ? 'پاک کردن انتخاب‌ها' : 'انتخاب همه');
        pageSelect.hidden = !canSend();
        pageSelect.disabled = retrying || !canSend() || !detailTable;

        root.querySelectorAll('[data-dashboard-select]').forEach(box => {
            const row = detailRows[Number(box.dataset.dashboardSelect)];
            box.checked = !!row && selected.has(invoiceKey(row));
            box.disabled = retrying;
        });

        const visibleRows = detailTable
            ? detailTable.rows({ page: 'current', search: 'applied' }).data().toArray()
            : [];
        const visibleSelected = visibleRows.filter(row => selected.has(invoiceKey(row))).length;
        pageSelect.disabled = retrying || !canSend() || visibleRows.length === 0;
        pageSelect.checked = visibleRows.length > 0 && visibleSelected === visibleRows.length;
        pageSelect.indeterminate = visibleSelected > 0 && visibleSelected < visibleRows.length;
    }

    function markState(state) {
        root.querySelectorAll('[data-dashboard-state]').forEach(item => {
            item.setAttribute('aria-pressed',
                String(Number(item.dataset.dashboardState) === state));
        });
    }

    function createInvoiceTable() {
        if (detailTable) return detailTable;

        const textRenderer = $.fn.dataTable.render.text();
        detailTable = $('#dashboardInvoices').DataTable({
            data: [],
            pageLength: 10,
            lengthMenu: [10, 25, 50],
            order: [],
            autoWidth: false,
            deferRender: true,
            language: {
                emptyTable: 'صورتحسابی در این وضعیت وجود ندارد.',
                zeroRecords: 'نتیجه‌ای پیدا نشد.',
                search: 'جستجو در فهرست:',
                lengthMenu: 'نمایش _MENU_ ردیف',
                info: 'نمایش _START_ تا _END_ از _TOTAL_ صورتحساب',
                infoEmpty: 'بدون نتیجه',
                infoFiltered: '(از _MAX_ صورتحساب)',
                paginate: { next: 'بعدی', previous: 'قبلی' }
            },
            columns: [
                {
                    data: null,
                    orderable: false,
                    searchable: false,
                    render: (_, type, _row, meta) => type === 'display' && canSend()
                        ? '<input type="checkbox" data-dashboard-select="' + meta.row +
                            '" aria-label="انتخاب صورتحساب" />'
                        : ''
                },
                { data: 'RealInvoiceNumber', defaultContent: '', render: textRenderer },
                { data: 'StoreName', defaultContent: '', render: textRenderer },
                { data: 'CustomerName', defaultContent: '', render: textRenderer },
                { data: 'PersianCreateDate', defaultContent: '', render: textRenderer },
                {
                    data: 'NetPrice',
                    defaultContent: '',
                    render: (value, type) => type === 'display'
                        ? number.format(Number(value) || 0) : value
                },
                {
                    data: 'TotalTax',
                    defaultContent: '',
                    render: (value, type) => type === 'display'
                        ? number.format(Number(value) || 0) : value
                },
                { data: 'ReferenceNumber', defaultContent: '', render: textRenderer },
                { data: 'Caption', defaultContent: '', render: textRenderer }
            ],
            drawCallback: updateSelection
        });

        return detailTable;
    }

    async function showInvoices(state) {
        const group = states.get(state);
        if (!group) return;

        const requestId = ++detailRequest;
        activeState = state;
        markState(state);

        const panel = byId('dashboardDetails');
        const hint = byId('dashboardDetailsStatus');
        panel.hidden = false;
        panel.setAttribute('aria-busy', 'true');
        byId('dashboardDetailsTitle').textContent = 'صورتحساب‌های ' + group.label;
        hint.textContent = root.dataset.demo === 'true'
            ? 'در حال آماده‌سازی فهرست آزمایشی…'
            : 'در حال دریافت صورتحساب‌ها…';
        detailRows = [];
        selected.clear();
        updateSelection();

        const table = createInvoiceTable();
        table.search('').clear().draw();

        try {
            let rows;
            if (root.dataset.demo === 'true') {
                rows = sampleInvoices(state);
            } else {
                const url = new URL(root.dataset.detailsUrl, window.location.origin);
                url.searchParams.set('status', String(state));
                const response = await fetch(url, {
                    credentials: 'same-origin',
                    cache: 'no-store'
                });
                const result = await response.json();
                if (!response.ok || result.Success !== true || !Array.isArray(result.Rows))
                    throw new Error(result.Message || 'فهرست دریافت نشد.');
                rows = result.Rows;
            }
            if (requestId !== detailRequest) return;

            detailRows = rows;
            table.clear().rows.add(rows).draw();
            table.columns.adjust();
            updateSelection();
            hint.textContent = number.format(rows.length) + ' صورتحساب · ' + group.label +
                (root.dataset.demo === 'true' ? ' · دادهٔ آزمایشی' : '');
        } catch (error) {
            if (requestId === detailRequest)
                hint.textContent = error.message ||
                    'فهرست دریافت نشد؛ دوباره روی وضعیت کلیک کنید.';
        } finally {
            if (requestId === detailRequest) panel.setAttribute('aria-busy', 'false');
        }
    }

    async function sendSelected() {
        if (retrying || !canSend() || selected.size === 0) return;

        const invoices = detailRows.filter(row => selected.has(invoiceKey(row)));
        if (invoices.length === 0 || invoices.length > 100) return;

        const action = activeState === 3 ? 'ارسال مجدد' : 'ارسال';
        const confirmation = action + ' ' + number.format(invoices.length) +
            ' صورتحساب انتخاب‌شده انجام شود؟';
        if (!window.confirm(confirmation)) return;

        if (root.dataset.demo === 'true') {
            selected.clear();
            updateSelection();
            byId('dashboardDetailsStatus').textContent =
                'حالت آزمایشی: عملیات ' + action + ' برای ' +
                number.format(invoices.length) +
                ' صورتحساب شبیه‌سازی شد؛ هیچ فاکتوری واقعاً ارسال نشد.';
            return;
        }

        retrying = true;
        byId('dashboardDetailsStatus').textContent = 'در حال ' + action +
            ' صورتحساب‌های انتخاب‌شده…';
        updateSelection();

        try {
            const response = await fetch(root.dataset.sendUrl, {
                method: 'POST',
                credentials: 'same-origin',
                headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
                body: JSON.stringify(invoices.map(row => ({
                    InvoiceID: row.InvoiceID,
                    StoreID: row.StoreID,
                    BookerWorkstationID: row.BookerWorkstationID,
                    Status: row.Status
                })))
            });
            const result = await response.json();
            if (!response.ok)
                throw new Error(result.Message || 'ارسال فاکتورها ناموفق بود.');

            selected.clear();
            retrying = false;
            await load();
            byId('dashboardDetailsStatus').textContent =
                result.Message || 'درخواست ارسال فاکتورها انجام شد.';
        } catch (error) {
            byId('dashboardDetailsStatus').textContent =
                error.message || 'ارسال فاکتورها ناموفق بود.';
        } finally {
            retrying = false;
            updateSelection();
        }
    }

    function setChartData(data) {
        root.querySelectorAll('[data-value]').forEach(item => {
            item.textContent = number.format(data[item.dataset.value]);
        });

        const max = Math.max(1, ...groups.map(group => data[group.key]));
        root.querySelectorAll('[data-bar]').forEach(item => {
            const count = data[item.dataset.bar];
            item.style.width = (count / max * 100) + '%';
        });

        let offset = 0;
        const segments = [];
        const legend = byId('dashboardPieLegend');
        legend.replaceChildren();

        for (const group of groups) {
            const percent = data.Total ? data[group.key] / data.Total * 100 : 0;
            if (data[group.key])
                segments.push(group.color + ' ' + offset + '% ' +
                    (offset + percent) + '%');
            offset += percent;

            const row = document.createElement('li');
            const swatch = document.createElement('i');
            const name = document.createElement(group.state ? 'button' : 'span');
            const value = document.createElement('strong');

            if (group.state) {
                name.type = 'button';
                name.dataset.dashboardState = String(group.state);
                name.setAttribute('aria-controls', 'dashboardDetails');
                name.setAttribute('aria-pressed', String(activeState === group.state));
            }
            swatch.style.background = group.color;
            swatch.setAttribute('aria-hidden', 'true');
            name.textContent = group.label;
            value.textContent = number.format(data[group.key]) + ' (' +
                new Intl.NumberFormat('fa-IR', { maximumFractionDigits: 1 })
                    .format(percent) + '٪)';
            row.append(swatch, name, value);
            legend.append(row);
        }

        byId('dashboardPie').style.background = segments.length
            ? 'conic-gradient(' + segments.join(',') + ')'
            : '#e5ebf0';
        byId('dashboardPieTotal').textContent = number.format(data.Total);
        byId('dashboardBars').hidden = false;
        byId('dashboardPieContent').hidden = false;
        const checkedAt = new Date(data.CheckedAt).toLocaleString('fa-IR', {
            timeZone: 'Asia/Tehran'
        });
        byId('dashboardStatus').textContent = number.format(data.Total) + ' صورتحساب · ' +
            (root.dataset.demo === 'true'
                ? 'نمایش دادهٔ آزمایشی · زمان نمونه: '
                : 'آخرین بررسی: ') + checkedAt + ' (به وقت تهران)';
    }

    async function load() {
        const button = byId('dashboardRefresh');
        if (button.disabled) return;

        button.disabled = true;
        root.setAttribute('aria-busy', 'true');
        byId('dashboardError').hidden = true;
        byId('dashboardBars').hidden = true;
        byId('dashboardPieContent').hidden = true;
        root.querySelectorAll('[data-value]').forEach(item => { item.textContent = '—'; });
        byId('dashboardStatus').textContent = 'در حال دریافت آمار…';

        try {
            let data;
            if (root.dataset.demo === 'true') {
                data = sampleSummary();
            } else {
                const response = await fetch(root.dataset.url, {
                    credentials: 'same-origin',
                    cache: 'no-store'
                });
                data = await response.json();
                if (!response.ok) throw new Error(data.Message || 'آمار دریافت نشد.');
            }

            const keys = ['Unsent', 'Pending', 'Failed', 'Accepted', 'Other'];
            if (!['Total', ...keys].every(key =>
                Number.isSafeInteger(data[key]) && data[key] >= 0)
                || keys.reduce((sum, key) => sum + data[key], 0) !== data.Total
                || !Number.isFinite(Date.parse(data.CheckedAt)))
                throw new Error('پاسخ آمار معتبر نیست.');

            setChartData(data);
            if (activeState) await showInvoices(activeState);
        } catch (error) {
            byId('dashboardError').textContent = error instanceof SyntaxError
                ? 'پاسخ سرور معتبر نیست؛ دوباره تلاش کنید.'
                : error.message;
            byId('dashboardError').hidden = false;
            byId('dashboardStatus').textContent =
                'آمار در دسترس نیست؛ به‌روزرسانی آمار را بزنید.';
        } finally {
            button.disabled = false;
            root.setAttribute('aria-busy', 'false');
        }
    }

    root.querySelectorAll('.dashboard-bar-row').forEach(item => {
        const key = item.querySelector('[data-bar]')?.dataset.bar;
        const group = groups.find(candidate => candidate.key === key);
        if (!group?.state) return;

        item.dataset.dashboardState = String(group.state);
        item.setAttribute('role', 'button');
        item.tabIndex = 0;
        item.setAttribute('aria-controls', 'dashboardDetails');
        item.setAttribute('aria-label', 'نمایش صورتحساب‌های ' + group.label);
        item.addEventListener('keydown', event => {
            if (event.key === 'Enter' || event.key === ' ') {
                event.preventDefault();
                showInvoices(group.state);
            }
        });
    });

    document.querySelectorAll('.sidebar-menu li.active')
        .forEach(item => item.classList.remove('active'));
    byId('menu-omid-dashboard')?.classList.add('active');
    byId('dashboardRefresh').addEventListener('click', load);
    byId('dashboardSendSelected').addEventListener('click', sendSelected);
    byId('dashboardSelectAll').addEventListener('click', () => {
        if (retrying || !canSend() || !detailTable) return;
        if (selected.size > 0) {
            selected.clear();
            updateSelection();
            return;
        }

        const matches = detailTable.rows({ search: 'applied' }).data().toArray();
        matches.slice(0, 100).forEach(row => selected.add(invoiceKey(row)));
        updateSelection();
        byId('dashboardDetailsStatus').textContent = matches.length > 100
            ? '۱۰۰ فاکتور اول نتایج انتخاب شد. برای ارسال موارد بیشتر، آن‌ها را جداگانه انتخاب کنید.'
            : number.format(selected.size) + ' فاکتور از فهرست انتخاب شد.';
    });

    root.addEventListener('click', event => {
        const target = event.target.closest('[data-dashboard-state]');
        if (target) showInvoices(Number(target.dataset.dashboardState));
    });

    root.addEventListener('change', event => {
        const checkbox = event.target.closest('[data-dashboard-select]');
        if (!checkbox || retrying || !canSend()) return;

        const row = detailRows[Number(checkbox.dataset.dashboardSelect)];
        if (!row) return;

        const key = invoiceKey(row);
        if (checkbox.checked && selected.size < 100) selected.add(key);
        else if (!checkbox.checked) selected.delete(key);
        else {
            checkbox.checked = false;
            byId('dashboardDetailsStatus').textContent =
                'در هر نوبت حداکثر ۱۰۰ فاکتور انتخاب کنید.';
        }
        updateSelection();
    });

    byId('dashboardSelectPage').addEventListener('change', event => {
        if (retrying || !canSend() || !detailTable) return;
        const visibleRows = detailTable.rows({
            page: 'current',
            search: 'applied'
        }).data().toArray();

        for (const row of visibleRows) {
            if (event.target.checked && selected.size < 100)
                selected.add(invoiceKey(row));
            else if (!event.target.checked)
                selected.delete(invoiceKey(row));
        }
        updateSelection();
        if (event.target.checked && selected.size === 100)
            byId('dashboardDetailsStatus').textContent =
                'در هر نوبت حداکثر ۱۰۰ فاکتور انتخاب کنید.';
    });

    byId('dashboardDetailsClose').addEventListener('click', () => {
        ++detailRequest;
        const previous = activeState;
        activeState = null;
        markState(null);
        byId('dashboardDetails').hidden = true;
        byId('dashboardDetails').setAttribute('aria-busy', 'false');
        root.querySelector('.dashboard-metric[data-dashboard-state="' + previous + '"]')
            ?.focus();
    });

    load();
})();
