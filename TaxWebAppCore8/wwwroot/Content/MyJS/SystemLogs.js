(function () {
    'use strict';
    const page = document.querySelector('.system-logs');
    if (!page) return;
    const entries = Array.from(page.querySelectorAll('.logs-entry'));
    const expand = page.querySelector('[data-expand-logs]');
    function updateExpand() {
        if (!expand) return;
        const allOpen = entries.length > 0 && entries.every(entry => entry.open);
        expand.setAttribute('aria-expanded', String(allOpen));
        expand.querySelector('span').textContent = allOpen ? 'بستن همه' : 'بازکردن همه';
        expand.querySelector('i').className = allOpen ? 'fa fa-compress' : 'fa fa-expand';
    }
    if (expand) expand.addEventListener('click', function () {
        const shouldOpen = !entries.every(entry => entry.open);
        entries.forEach(entry => { entry.open = shouldOpen; });
        updateExpand();
    });
    entries.forEach(entry => entry.addEventListener('toggle', updateExpand));
    page.querySelectorAll('[data-copy-log]').forEach(button => button.addEventListener('click', async function () {
        const entry = button.closest('.logs-entry');
        const status = entry.querySelector('.logs-copy-status');
        const text = entry.querySelector('.js-log-time').textContent.trim() + ' — ' +
            entry.querySelector('.js-log-level').textContent.trim() + ' — ' +
            entry.querySelector('.js-log-file').textContent.trim() + '\n' + entry.querySelector('.js-log-text').textContent;
        status.textContent = '';
        button.disabled = true;
        try {
            if (navigator.clipboard && navigator.clipboard.writeText) await navigator.clipboard.writeText(text);
            else {
                const input = document.createElement('textarea');
                input.value = text;
                input.style.cssText = 'position:fixed;opacity:0;pointer-events:none';
                document.body.appendChild(input);
                let copied;
                try { input.select(); copied = document.execCommand('copy'); }
                finally { input.remove(); button.focus(); }
                if (!copied) throw new Error('copy-failed');
            }
            button.querySelector('i').className = 'fa fa-check';
            button.querySelector('span').textContent = 'کپی شد';
            setTimeout(function () {
                button.querySelector('i').className = 'fa fa-copy';
                button.querySelector('span').textContent = 'کپی';
            }, 2000);
        } catch (_) { status.textContent = 'کپی انجام نشد؛ متن را انتخاب کنید.'; }
        finally { button.disabled = false; }
    }));
}());
