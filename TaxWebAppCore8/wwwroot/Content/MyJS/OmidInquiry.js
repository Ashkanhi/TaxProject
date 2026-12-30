(function () {
    "use strict";

    const page = document.getElementById("omidInquiryPage");
    if (!page) return;
    const isRimaCalculate = page.dataset.provider === "RimaCalculate";
    const providerName = isRimaCalculate ? "ریما" : "امید";
    if (isRimaCalculate) document.getElementById("menu-inquiry")?.classList.add("active");

    const fromDate = document.getElementById("txtFromDate");
    const toDate = document.getElementById("txtToDate");
    const stateFilter = document.getElementById("cmdStat");
    const storesFilter = document.getElementById("cmbStores");
    const searchButton = document.getElementById("btnSearchInq");
    const submitButton = document.getElementById("omidInquirySubmit");
    const exportButton = document.getElementById("btnExportExcelInq");
    const checkButton = document.getElementById("btnCheckConnection1");
    const selectAll = document.getElementById("omidInquirySelectAll");
    const rows = document.getElementById("omidInquiryRows");
    const status = document.getElementById("omidInquiryStatus");

    let invoices = [];
    let visibleInvoices = [];
    let busy = false;
    const selectedIds = new Set();
    let enqueueing = false;
    let polling = false;
    let pollTimer;

    function isInquiring(invoice) {
        return invoice.InquiryPhase === "Queued" || invoice.InquiryPhase === "Running" ||
            invoice.InquiryPhase === "Finished";
    }

    function canInquire(invoice) {
        if (isRimaCalculate && typeof invoice.CanInquire === "boolean")
            return !isInquiring(invoice) && invoice.CanInquire;
        return !isInquiring(invoice) && (!isRimaCalculate || invoice.State === "Pending");
    }

    // پیام فارسی از پاسخ ذخیره‌شده استخراج می‌شود؛ JSON خام فقط در جزئیات همان ردیف است.
    function inquiryResultText(invoice) {
        if (isRimaCalculate) return invoice.InquiryMessage || "—";
        if (invoice.InquiryPhase === "Queued") return "در صف استعلام";
        let response;
        try { response = JSON.parse(invoice.LastInquiryResponseJson || "null"); } catch (_) { }
        let message = "";
        if (response && response.success === false) message = response.message || "استعلام ناموفق بود.";
        else if (invoice.LastInquiryUtc) {
            if (invoice.State === "Accepted") message = "صورتحساب تأیید شد.";
            else if (invoice.State === "Failed") {
                let data = response?.data;
                if (data && !Array.isArray(data) && data.success !== undefined) data = data.data;
                const requestId = String(invoice.RequestId || '').trim().toLowerCase();
                const candidates = Array.isArray(data) ? data : data ? [data] : [];
                const matching = candidates.filter(item => requestId &&
                    String(item.requestId || '').trim().toLowerCase() === requestId);
                const row = matching.length === 1 ? matching[0] : null;
                const errors = row?.errors || row?.inquiryResultModel?.data?.error;
                message = "صورتحساب رد شد. " + readableError(errors ? JSON.stringify(errors) : invoice.LastError);
            }
            else message = "هنوز نتیجهٔ نهایی دریافت نشده است.";
        } else message = "هنوز استعلام نشده است.";
        return invoice.InquiryPhase === "Running" ? "در حال استعلام — " + message : message;
    }

    function readableError(value) {
        if (!value) return "جزئیات پاسخ را بررسی کنید.";
        try {
            const errors = JSON.parse(value);
            if (Array.isArray(errors)) return errors.map(x => x.message || x.Message || String(x)).join("؛ ");
        } catch (_) { }
        return String(value);
    }

    function renderInquiryCell(cell, invoice) {
        const signature = JSON.stringify([invoice.RequestId, invoice.InquiryPhase, invoice.State, invoice.LastError,
            invoice.LastInquiryUtc, invoice.LastInquiryResponseJson, invoice.InquiryMessage]);
        if (cell.dataset.signature === signature) return;
        cell.dataset.signature = signature;
        cell.className = "inquiry-result";
        cell.replaceChildren();
        const note = document.createElement("div");
        note.textContent = inquiryResultText(invoice);
        cell.appendChild(note);
        if (invoice.LastInquiryUtc) {
            const time = document.createElement("small");
            time.textContent = "آخرین پاسخ: " + new Date(invoice.LastInquiryUtc +
                (/Z$|[+-]\d\d:\d\d$/.test(invoice.LastInquiryUtc) ? "" : "Z")).toLocaleString("fa-IR");
            cell.appendChild(time);
        }
        if (invoice.LastInquiryResponseJson) {
            const details = document.createElement("details");
            const summary = document.createElement("summary");
            summary.textContent = "جزئیات پاسخ";
            const pre = document.createElement("pre");
            pre.textContent = invoice.LastInquiryResponseJson;
            details.append(summary, pre);
            cell.appendChild(details);
        }
    }


    function setStatus(message, error) {
        status.className = error ? "alert alert-danger" : "alert alert-info";
        status.textContent = message;
    }

    function stateCaption(value) {
        const captions = {
            Pending: "در انتظار تعیین وضعیت",
            Unknown: "وضعیت نامشخص",
            Accepted: "تأییدشده",
            Failed: "ارسال‌شده با خطا"
        };
        return captions[value] || value || "—";
    }

    function money(value) {
        if (value === null || value === undefined) return "—";
        return new Intl.NumberFormat("fa-IR").format(value);
    }

    function addTextCell(tr, value) {
        const cell = document.createElement("td");
        cell.textContent = value === null || value === undefined || value === ""
            ? "—" : String(value);
        tr.appendChild(cell);
        return cell;
    }

    function selectedInvoices() {
        return visibleInvoices.filter(function (invoice) {
            return selectedIds.has(invoice.InvoiceId) && canInquire(invoice);
        });
    }

    function updateButtons() {
        const count = selectedInvoices().length;
        submitButton.disabled = busy || enqueueing || count === 0;
        exportButton.disabled = busy || visibleInvoices.length === 0;
        searchButton.disabled = busy || enqueueing;
        submitButton.innerHTML = '<i class="fa fa-bolt" aria-hidden="true"></i> ' +
            "استعلام صورتحساب" + (count ? " (" + count + ")" : "");
        const selectableCount = visibleInvoices.filter(canInquire).length;
        selectAll.checked = selectableCount > 0 && count === selectableCount;
        selectAll.disabled = selectableCount === 0;
    }

    function renderRows() {
        rows.replaceChildren();

        if (visibleInvoices.length === 0) {
            const tr = document.createElement("tr");
            const td = addTextCell(tr, "فاکتوری مطابق جستجو پیدا نشد.");
            td.colSpan = 13;
            rows.appendChild(tr);
            updateButtons();
            return;
        }

        visibleInvoices.forEach(function (invoice, index) {
            const tr = document.createElement("tr");
            tr.dataset.invoiceId = invoice.InvoiceId;
            const selectionCell = document.createElement("td");
            const checkbox = document.createElement("input");
            checkbox.type = "checkbox";
            checkbox.disabled = !canInquire(invoice);
            checkbox.checked = selectedIds.has(invoice.InvoiceId);
            checkbox.setAttribute("aria-label", "انتخاب فاکتور " +
                (invoice.InvoiceNumber || invoice.InvoiceId));
            checkbox.addEventListener("change", function () {
                if (checkbox.checked) selectedIds.add(invoice.InvoiceId);
                else selectedIds.delete(invoice.InvoiceId);
                updateButtons();
            });
            selectionCell.appendChild(checkbox);
            tr.appendChild(selectionCell);

            addTextCell(tr, index + 1);
            addTextCell(tr, invoice.InvoiceId);
            addTextCell(tr, invoice.StoreName);
            addTextCell(tr, invoice.InvoiceNumber);
            addTextCell(tr, stateCaption(invoice.State));
            addTextCell(tr, invoice.LastError ||
                (invoice.State === "Pending" ? "نتیجهٔ نهایی هنوز مشخص نیست." : ""));
            addTextCell(tr, invoice.InvoiceDate);
            addTextCell(tr, invoice.CustomerName);
            addTextCell(tr, invoice.InquirySource || "رکورد محلی امید");
            const inquiryCell = addTextCell(tr, "");
            renderInquiryCell(inquiryCell, invoice);
            addTextCell(tr, money(invoice.NetPrice));
            addTextCell(tr, money(invoice.TotalTax));

            rows.appendChild(tr);
        });

        updateButtons();
    }

    function applyLocalFilters() {
        const wantedState = stateFilter.value;
        const wantedStores = new Set(Array.from(storesFilter.selectedOptions)
            .map(function (option) { return option.value; })
            .filter(Boolean));

        visibleInvoices = invoices.filter(function (invoice) {
            if (wantedState === "InquiryError") { if (!invoice.InquiryFailed) return false; }
            else if (wantedState && invoice.State !== wantedState) return false;
            if (wantedStores.size > 0 &&
                !wantedStores.has(String(invoice.StoreId))) return false;
            return true;
        });

        selectedIds.clear();
        renderRows();
        setStatus(visibleInvoices.length + " فاکتور قابل‌استعلام نمایش داده شد.");
    }

    async function loadStores() {
        try {
            const response = await fetch(page.dataset.storesUrl, {
                headers: { Accept: "application/json" }
            });
            const data = await response.json();
            if (!response.ok || data.success !== true ||
                !Array.isArray(data.data)) return;

            storesFilter.replaceChildren();
            for (const store of data.data) {
                const option = document.createElement("option");
                option.value = store.StoreID;
                option.textContent = store.Name || String(store.StoreID);
                storesFilter.appendChild(option);
            }
            OmidStoreFilter.init(storesFilter);
        } catch (error) {
            console.error("خواندن فروشگاه‌های " + providerName + " ناموفق بود.", error);
        }
    }

    async function loadInvoices() {
        if (busy || enqueueing) return;

        const start = fromDate.value.trim();
        const end = toDate.value.trim();
        if (!start || !end) {
            invoices = [];
            visibleInvoices = [];
            selectedIds.clear();
            renderRows();
            setStatus("هر دو تاریخ شروع و پایان را وارد کنید.", true);
            return;
        }

        const url = new URL(page.dataset.listUrl, window.location.origin);
        if (start && end) {
            url.searchParams.set("fromDate", start);
            url.searchParams.set("toDate", end);
        }

        busy = true;
        updateButtons();
        setStatus("در حال خواندن فاکتورهای قابل‌استعلام...");

        try {
            const response = await fetch(url.toString(), {
                headers: { Accept: "application/json" }
            });
            const data = await response.json();
            if (!response.ok || data.success !== true ||
                !Array.isArray(data.data)) {
                throw new Error(data.message || "خواندن فهرست ناموفق بود.");
            }

            invoices = data.data;

            applyLocalFilters();
            await refreshInquiryStatuses();
        } catch (error) {
            invoices = [];
            visibleInvoices = [];
            selectedIds.clear();
            renderRows();
            setStatus(error.message || "خطا در خواندن فاکتورها.", true);
        } finally {
            busy = false;
            renderRows();
        }
    }

    // این درخواست کوتاه است و فقط آخرین وضعیت دیتابیس را می‌خواند؛ استعلام امید را تکرار نمی‌کند.
    async function refreshInquiryStatuses() {
        if (isRimaCalculate || polling || !visibleInvoices.length) return;
        polling = true;
        try {
            const ids = visibleInvoices.map(x => x.InvoiceId);
            for (let start = 0; start < ids.length; start += 100) {
                const response = await fetch(page.dataset.statusUrl, {
                    method: "POST", headers: { "Content-Type": "application/json" },
                    body: JSON.stringify(ids.slice(start, start + 100))
                });
                if (!response.ok) throw new Error("خواندن آخرین نتیجه ناموفق بود؛ دوباره بررسی می‌شود.");
                const data = await response.json();
                for (const saved of data.data || []) {
                    const invoice = invoices.find(x => x.InvoiceId.toLowerCase() === saved.InvoiceId.toLowerCase());
                    if (!invoice) continue;
                    Object.assign(invoice, saved);
                    const tr = Array.from(rows.children).find(x => x.dataset.invoiceId === invoice.InvoiceId);
                    if (tr) {
                        tr.cells[5].textContent = stateCaption(invoice.State);
                        tr.cells[6].textContent = invoice.LastError ? readableError(invoice.LastError) : "—";
                        renderInquiryCell(tr.cells[10], invoice);
                        tr.cells[0].querySelector("input").disabled = isInquiring(invoice);
                    }
                }
            }
            updateButtons();
        } catch (error) {
            setStatus("خواندن آخرین نتایج ناموفق بود؛ تلاش مجدد انجام می‌شود. کار پس‌زمینه با بستن صفحه متوقف نمی‌شود.", true);
        } finally { polling = false; }
    }

    async function pollInquiryStatuses() {
        await refreshInquiryStatuses();
        pollTimer = setTimeout(pollInquiryStatuses,
            invoices.some(isInquiring) ? 3000 : 15000);
    }

    async function inquireSelected(selected) {
        if (busy || enqueueing) return;
        selected = selected || selectedInvoices();
        if (!selected.length) return;
        enqueueing = true;
        updateButtons();
        let processed = 0;
        let failed = 0;
        if (isRimaCalculate) setStatus("در حال استعلام فاکتورهای انتخاب‌شده از ریما…");
        try {
            for (let start = 0; start < selected.length; start += 100) {
                const batch = selected.slice(start, start + 100);
                const response = await fetch(page.dataset.inquiryUrl, {
                    method: "POST", headers: { "Content-Type": "application/json", Accept: "application/json" },
                    body: JSON.stringify(batch.map(x => x.InvoiceId))
                });
                const data = await response.json();
                if (!response.ok || data.success !== true)
                    throw new Error(data.message || "ثبت استعلام ناموفق بود.");
                if (isRimaCalculate) {
                    const results = new Map((data.data || []).map(item => [item.InvoiceId.toLowerCase(), item]));
                    for (const item of batch) {
                        const result = results.get(item.InvoiceId.toLowerCase());
                        if (result) Object.assign(item, result);
                        if (!result || result.InquiryFailed || result.State === "Failed") failed++;
                    }
                    processed += batch.length;
                    if (batch.some(item => typeof item.CanInquire === "boolean")) applyLocalFilters();
                    else renderRows();
                } else {
                    for (const item of batch) item.InquiryPhase = "Queued";
                }
                for (const item of batch) selectedIds.delete(item.InvoiceId);
            }
            if (isRimaCalculate)
                setStatus(processed + " فاکتور بررسی شد. تعداد موارد دارای خطا: " + failed, failed > 0);
            else
                setStatus("استعلام در پس‌زمینه ادامه دارد. می‌توانید از صفحه استفاده کنید؛ نتیجهٔ هر صورتحساب در ستون نتیجه استعلام به‌روز می‌شود.");
        } catch (error) {
            setStatus(error.message || "ثبت استعلام ناموفق بود؛ وضعیت جدول را بررسی کنید.", true);
        } finally {
            enqueueing = false;
            renderRows();
            await refreshInquiryStatuses();
            if (!isRimaCalculate) {
                clearTimeout(pollTimer);
                pollTimer = setTimeout(pollInquiryStatuses, 3000);
            }
        }
    }

    function csvCell(value) {
        let text = value == null ? "" : String(value);
        // جلوگیری از تفسیر متن‌های دیتابیس به‌عنوان فرمول در Excel.
        if (/^[=+\-@]/.test(text)) text = "'" + text;
        return '"' + text.replace(/"/g, '""') + '"';
    }

    function exportForExcel() {
        if (!visibleInvoices.length) return;
        const headers = ["شماره فاکتور", "تاریخ ثبت", "شعبه", "مشتری",
            "وضعیت " + providerName, "شناسه پیگیری", "نتیجه استعلام", "مبلغ خالص", "مالیات"];
        const lines = [headers.map(csvCell).join(",")];
        for (const item of visibleInvoices) {
            lines.push([item.InvoiceNumber, item.InvoiceDate, item.StoreName,
                item.CustomerName, stateCaption(item.State), item.TrackingId,
                inquiryResultText(item), item.NetPrice, item.TotalTax].map(csvCell).join(","));
        }
        const blob = new Blob(["\uFEFF" + lines.join("\r\n")],
            { type: "text/csv;charset=utf-8" });
        const url = URL.createObjectURL(blob);
        const link = document.createElement("a");
        link.href = url;
        link.download = page.dataset.provider + "Inquiry.csv";
        document.body.appendChild(link);
        link.click();
        link.remove();
        setTimeout(function () { URL.revokeObjectURL(url); }, 1000);
    }

    async function checkConnection() {
        checkButton.disabled = true;
        setStatus("در حال بررسی ارتباط با " + providerName + "…");
        try {
            const response = await fetch(page.dataset.checkUrl, {
                headers: { Accept: "application/json" }
            });
            const data = await response.json();
            if (isRimaCalculate) {
                const connected = response.ok && data.success === true && data.Data === true;
                setStatus(connected ? "ارتباط با ریما برقرار است." : "تست ارتباط با ریما ناموفق بود.", !connected);
            } else {
                setStatus(data.message || "پاسخ تست ارتباط دریافت شد.",
                    !response.ok || data.success !== true);
            }
        } catch (error) {
            setStatus(error.message || "تست ارتباط ناموفق بود.", true);
        } finally {
            checkButton.disabled = false;
        }
    }

    selectAll.addEventListener("change", function () {
        for (const invoice of visibleInvoices) {
            if (selectAll.checked && canInquire(invoice)) selectedIds.add(invoice.InvoiceId);
            else selectedIds.delete(invoice.InvoiceId);
        }
        renderRows();
    });
    document.getElementById("frmSearch").addEventListener("submit", function (e) {
        e.preventDefault();
        loadInvoices();
    });
    searchButton.addEventListener("click", loadInvoices);
    submitButton.addEventListener("click", function () { inquireSelected(); });
    exportButton.addEventListener("click", exportForExcel);
    checkButton.addEventListener("click", checkConnection);
    stateFilter.addEventListener("change", applyLocalFilters);
    $(storesFilter).on("change.omidInquiry", applyLocalFilters);

    loadStores();
    if (!isRimaCalculate) pollTimer = setTimeout(pollInquiryStatuses, 3000);
})();
