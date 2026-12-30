(function () {
    'use strict';
    let activeFilter = null, pageRequest = null, pageSequence = 0, searchTimer, locked = false;
    let detailRequest = null, detailSequence = 0;
    const number = new Intl.NumberFormat('fa-IR', { maximumFractionDigits: 6 });
    function status(message, error) {
        $('#independentInvoiceListStatus').text(message).toggleClass('is-error', !!error);
    }
    function setLocked(value) {
        locked = value;
        const wrapper = document.getElementById('tblDoNotSend_wrapper');
        if (wrapper) { wrapper.inert = value; wrapper.setAttribute('aria-busy', String(value)); }
        $('#omidInvoiceSearch').prop('disabled', value);
    }
    function updateSelection() {
        if (!tblDoNotSend) return;
        let selectable = 0;
        $(tblDoNotSend.rows({ page: 'current' }).nodes()).each(function () {
            const data = tblDoNotSend.row(this).data();
            const allowed = canSelect(data);
            if (allowed) selectable++; else this.classList.remove('row_selected');
            const isSelected = this.classList.contains('row_selected');
            this.setAttribute('aria-selected', String(isSelected));
            const button = this.querySelector('.independent-invoice-select');
            if (!button) return;
            button.disabled = !allowed;
            button.title = allowed ? '' : data.SelectionBlockedReason || 'ابتدا خطای صورتحساب را برطرف کنید.';
            button.setAttribute('aria-pressed', String(isSelected));
            button.setAttribute('aria-label', (!allowed ? 'صورتحساب غیرقابل انتخاب ' : isSelected ? 'لغو انتخاب صورتحساب ' : 'انتخاب صورتحساب ') + button.dataset.invoiceNumber);
            button.querySelector('.independent-invoice-select-label').textContent = !allowed ? 'دارای خطا' : isSelected ? 'انتخاب شد' : 'انتخاب';
        });
        const selected = tblDoNotSend.rows('.row_selected').data().length;
        $('#independentInvoiceSelectedCount').text(number.format(selected) + ' انتخاب‌شده');
        $('#btnSendGroupForTax').prop('disabled', locked || !selected);
        $('#btnSelectAll').prop('disabled', locked || !selectable);
    }
    function canSelect(row) { return !!row && row.CanSelectForSend === true; }
    function selectPage() {
        if (locked) return;
        const rows = $(tblDoNotSend.rows({ page: 'current' }).nodes()).filter(function () { return canSelect(tblDoNotSend.row(this).data()); });
        rows.toggleClass('row_selected', rows.not('.row_selected').length > 0);
        updateSelection();
    }
    function reload() {
        activeFilter = Object.assign({}, CreateFilter(), { ErrorTypeID: $('#cmbErrorTypes').val() });
        tblDoNotSend.ajax.reload(null, true);
    }
    function clear() {
        activeFilter = null;
        tblDoNotSend.ajax.reload(null, true);
    }
    function loadPage(request, callback) {
        const sequence = ++pageSequence;
        if (pageRequest) pageRequest.abort();
        if (!activeFilter) {
            ListOffAllInvoice = [];
            callback({ draw: request.draw, recordsTotal: 0, recordsFiltered: 0, data: [] });
            status('بازهٔ تاریخ را انتخاب کنید و جستجو را بزنید.');
            setButtonsDesible(false); updateSelection(); return;
        }
        setButtonsDesible(true);
        status('در حال دریافت صفحه…');
        pageRequest = $.ajax({
            url: '/SendInvoice/GetIndependentInvoicePage', type: 'POST',
            data: { searchFilter: activeFilter, draw: request.draw, start: request.start, length: request.length, searchText: request.search.value },
            success: function (response) {
                if (sequence !== pageSequence) return;
                if (!response.success) { failed(response.message); return; }
                // If sending removed the last rows of the last page, return to an existing page.
                if (!response.data.length && response.recordsFiltered > 0 && request.start >= response.recordsFiltered) {
                    tblDoNotSend.page(Math.floor((response.recordsFiltered - 1) / request.length)).draw('page');
                    return;
                }
                ListOffAllInvoice = response.data;
                callback(response);
                status(number.format(response.recordsFiltered) + ' صورتحساب؛ ' + number.format(response.data.length) + ' ردیف در صفحهٔ جاری.');
            },
            error: function (xhr, reason) {
                if (sequence !== pageSequence || reason === 'abort') return;
                failed(xhr.responseJSON && xhr.responseJSON.message);
            },
            complete: function () {
                if (sequence !== pageSequence) return;
                pageRequest = null;
                setButtonsDesible(false); updateSelection();
            }
        });
        function failed(message) {
            ListOffAllInvoice = [];
            callback({ draw: request.draw, recordsTotal: 0, recordsFiltered: 0, data: [] });
            status(message || 'فهرست دریافت نشد؛ دوباره جستجو کنید.', true);
        }
    }
    function init() {
        const text = $.fn.dataTable.render.text();
        const calculatedAmount = (value, type, row) => row.SelectionIssueCode === 'MissingTaxGroup' ? '—' : text.display(value == null ? '' : String(value));
        tblDoNotSend = $('#tblDoNotSend').DataTable({
            serverSide: true, processing: true, ajax: loadPage,
            dom: 'lrtip', paging: true, pageLength: 25, lengthChange: true,
            lengthMenu: [[10, 25, 50, 100], ['۱۰', '۲۵', '۵۰', '۱۰۰']],
            language: tablePersianPacketlang, searching: true, ordering: false, autoWidth: false,
            columns: [
                {
                    data: null, title: 'انتخاب', className: 'independent-invoice-select-cell', orderable: false, searchable: false,
                    defaultContent: '<button type="button" class="independent-invoice-select" aria-pressed="false"><span class="independent-invoice-select-mark" aria-hidden="true"></span><span class="independent-invoice-select-label">انتخاب</span></button>'
                },
                { data: 'fSendState', visible: false, searchable: false },
                { data: null, title: 'ردیف', render: (_, type, row, meta) => meta.row + meta.settings._iDisplayStart + 1 },
                { data: 'InvoiceId', visible: false, searchable: false },
                { data: 'StoreID', visible: false, searchable: false },
                { data: 'BookerWorkstationID', visible: false, searchable: false },
                { data: 'StoreName', title: 'شعبه', render: text, defaultContent: '' },
                { data: 'RealInvoiceNumber', title: 'شماره فاکتور', render: text },
                { data: 'SendStatStr', title: 'وضعیت', render: text },
                { data: 'fListOfErrorCaption', title: 'توضیح وضعیت', render: text, defaultContent: '' },
                { data: 'PersianCreateDate', title: 'تاریخ ثبت', render: text },
                { data: 'CustomerName', title: 'مشتری', render: text, defaultContent: '' },
                { data: 'InvoiceDescription', title: 'شرح', render: text, defaultContent: '' },
                { data: 'TotalPriceWithSeperator', title: 'مبلغ فاکتور (ریال)', render: calculatedAmount },
                { data: 'TotalDiscount', title: 'تخفیف', render: calculatedAmount },
                { data: 'NetPriceWithSeperator', title: 'مبلغ خالص (ریال)', render: calculatedAmount },
                { data: 'TotalTax', title: 'مالیات', render: calculatedAmount }
            ],
            createdRow: function (row, data) {
                row.tabIndex = 0;
                row.setAttribute('aria-label', 'صورتحساب ' + data.RealInvoiceNumber + '؛ Enter برای مشاهدهٔ جزئیات');
                row.setAttribute('aria-selected', 'false');
                const button = row.querySelector('.independent-invoice-select');
                button.dataset.invoiceNumber = data.RealInvoiceNumber;
                button.setAttribute('aria-label', 'انتخاب صورتحساب ' + data.RealInvoiceNumber);
                if (!canSelect(data)) {
                    $(row).addClass('independent-invoice-invalid');
                    if (data.SelectionIssueCode === 'MissingTaxGroup') $(row).addClass('independent-tax-group-error');
                    button.disabled = true;
                    button.title = data.SelectionBlockedReason || 'ابتدا خطای صورتحساب را برطرف کنید.';
                    button.setAttribute('aria-label', 'صورتحساب غیرقابل انتخاب ' + data.RealInvoiceNumber);
                    button.querySelector('.independent-invoice-select-label').textContent = 'دارای خطا';
                }
                if (Number(data.fSendState) === 3) $(row).addClass('row-error');
            }
        });
        $('#omidInvoiceSearch').attr('maxlength', '200').on('input', function () {
            const value = this.value;
            clearTimeout(searchTimer);
            searchTimer = setTimeout(() => tblDoNotSend.search(value).draw(), 350);
        });
        $('#tblDoNotSend tbody').on('click', 'tr', function () {
            if (locked || !canSelect(tblDoNotSend.row(this).data())) return;
            $(this).toggleClass('row_selected'); updateSelection();
        }).on('dblclick', 'tr', function (event) {
            if ($(event.target).closest('button, a, input').length) return;
            if (!locked) openDetails(tblDoNotSend.row(this).data());
        }).on('keydown', 'tr', function (event) {
            if (event.target !== this) return;
            if (event.key === 'Enter' && !locked) { event.preventDefault(); openDetails(tblDoNotSend.row(this).data()); }
            if (event.key === ' ' && !locked) {
                event.preventDefault();
                if (canSelect(tblDoNotSend.row(this).data())) { $(this).toggleClass('row_selected'); updateSelection(); }
            }
        });
        const dialog = document.getElementById('independentInvoiceDetails');
        dialog.querySelectorAll('[data-close-invoice]').forEach(button => button.addEventListener('click', () => dialog.close()));
        dialog.addEventListener('close', () => { detailSequence++; if (detailRequest) detailRequest.abort(); });
    }
    function openDetails(row) {
        if (!row) return;
        const sequence = ++detailSequence;
        if (detailRequest) detailRequest.abort();
        const dialog = document.getElementById('independentInvoiceDetails');
        const items = document.getElementById('independentInvoiceItemRows');
        const detailStatus = document.getElementById('independentInvoiceDetailsStatus');
        items.replaceChildren();
        dialog.querySelectorAll('[data-invoice-field]').forEach(field => { field.textContent = row[field.dataset.invoiceField] || '—'; });
        dialog.querySelectorAll('[data-invoice-money]').forEach(field => { field.textContent = row.SelectionIssueCode === 'MissingTaxGroup' ? '—' : number.format(row[field.dataset.invoiceMoney] || 0); });
        document.getElementById('independentInvoiceTitle').textContent = 'صورتحساب ' + row.RealInvoiceNumber;
        const caption = document.getElementById('independentInvoiceCaption');
        caption.textContent = row.fListOfErrorCaption || ''; caption.hidden = !caption.textContent;
        caption.classList.toggle('independent-tax-group-caption', row.SelectionIssueCode === 'MissingTaxGroup');
        document.getElementById('independentInvoiceItemCount').textContent = '';
        detailStatus.classList.remove('is-error'); detailStatus.textContent = 'در حال دریافت اقلام…';
        if (!dialog.open) dialog.showModal();
        detailRequest = $.ajax({
            url: '/SendInvoice/GetAllTissInfoItems', type: 'POST',
            data: { InvoiceID: row.InvoiceId, StoreID: row.StoreID, BookerWorkstationID: row.BookerWorkstationID },
            success: function (response) {
                if (sequence !== detailSequence) return;
                if (!response.success) { error(response.message); return; }
                const lines = response.Items || [];
                lines.forEach((line, index) => {
                    const tr = document.createElement('tr');
                    if (line.ValidationCode === 'MissingTaxGroup') tr.classList.add('independent-tax-group-error');
                    else if (line.ValidationMessage) tr.classList.add('independent-commodity-error');
                    const amount = value => value == null ? '—' : number.format(value);
                    const values = [number.format(index + 1), line.sstid || 'ثبت نشده', line.sstt, line.ValidationMessage || '—', line.mu,
                        amount(line.am), amount(line.fee), amount(line.prdis), amount(line.dis), amount(line.adis), amount(line.vam), amount(line.tsstam)];
                    values.forEach(value => { const td = document.createElement('td'); td.textContent = value == null ? '—' : value; tr.appendChild(td); });
                    items.appendChild(tr);
                });
                detailStatus.textContent = lines.length ? '' : 'این صورتحساب اقلام آماده ندارد.';
                document.getElementById('independentInvoiceItemCount').textContent = number.format(lines.length) + ' قلم';
            },
            error: function (xhr, reason) {
                if (sequence !== detailSequence || reason === 'abort') return;
                error(xhr.responseJSON && xhr.responseJSON.message);
            }
        });
        function error(message) {
            detailStatus.textContent = message || 'اقلام صورتحساب دریافت نشد؛ فرم را ببندید و دوباره باز کنید.';
            detailStatus.classList.add('is-error');
        }
    }
    window.IndependentRimaInvoicePanel = { init, reload, clear, selectPage, updateSelection, setLocked, canSelect };
}());
