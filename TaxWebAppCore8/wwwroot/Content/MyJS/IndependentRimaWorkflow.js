(() => {
    'use strict';
    const button = document.getElementById('btnIndependentLoad');
    if (!button) return;
    const status = document.getElementById('independentLoadStatus');
    button.addEventListener('click', async () => {
        if (button.disabled) return;
        button.disabled = true;
        status.textContent = 'در حال بارگذاری صورتحساب‌های جدید…';
        try {
            const filter = CreateFilter();
            const data = new FormData();
            for (const [key, value] of Object.entries(filter)) {
                if (Array.isArray(value)) value.forEach(item => data.append(key, item));
                else if (value !== null && value !== undefined && value !== '') data.append(key, value);
            }
            data.append('__RequestVerificationToken', document.querySelector('input[name="__RequestVerificationToken"]').value);
            const response = await fetch(button.dataset.url, { method: 'POST', credentials: 'same-origin', body: data });
            const result = await response.json();
            if (!response.ok) throw new Error(result.Message || 'بارگذاری انجام نشد.');
            status.textContent = result.Message;
            await getAllInvoiceList();
        } catch (error) {
            status.textContent = error.message || 'نتیجه دریافت نشد؛ جستجو کنید و در صورت نیاز بارگذاری را دوباره بزنید.';
        } finally { button.disabled = false; }
    });
})();
