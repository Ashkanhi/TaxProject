(function () {
    'use strict';
    const form = document.getElementById('customerSettingsForm');
    if (!form) return;
    const service = document.getElementById('setting-ServiceType');
    const rimaApiKey = document.getElementById('setting-RIMA_V0_API_KEY');
    const rimaLegacyFields = ['FILE_KEY_PRIVATE', 'CertificateName', 'PASSWORD']
        .map(key => document.getElementById('setting-' + key).closest('[data-services]'));
    const revealButtons = Array.from(form.querySelectorAll('[data-reveal]'));
    const serviceFamily = () => service.value === 'IndependentRimaCalculate' ? 'RimaCalculate' : service.value;
    function updateRimaAuthentication() {
        const useApiKey = serviceFamily() === 'RimaCalculate' &&
            (rimaApiKey.value.length > 0 || rimaApiKey.dataset.configured === 'true');
        rimaLegacyFields.forEach(field => {
            field.hidden = !field.dataset.services.split(' ').includes(serviceFamily()) || useApiKey;
        });
    }
    function mask(button) {
        document.getElementById(button.dataset.reveal).type = 'password';
        button.setAttribute('aria-pressed', 'false');
        button.setAttribute('aria-label', 'نمایش مقدار');
        button.querySelector('i').className = 'fa fa-eye';
    }
    revealButtons.forEach(button => button.addEventListener('click', () => {
        const input = document.getElementById(button.dataset.reveal);
        const reveal = input.type === 'password';
        input.type = reveal ? 'text' : 'password';
        button.setAttribute('aria-pressed', String(reveal));
        button.setAttribute('aria-label', reveal ? 'پنهان کردن مقدار' : 'نمایش مقدار');
        button.querySelector('i').className = reveal ? 'fa fa-eye-slash' : 'fa fa-eye';
    }));
    function updateService() {
        revealButtons.forEach(mask);
        document.getElementById('omidConnectionTest').hidden = service.value !== 'Omid';
        form.querySelectorAll('[data-services]').forEach(field => {
            const supported = field.dataset.services.split(' ');
            const visible = !field.dataset.services || supported.includes(serviceFamily());
            field.hidden = !visible;
            field.querySelectorAll('input, select').forEach(input => { input.disabled = !visible; });
        });
        // Keep supported hidden inputs enabled so saving preserves the legacy settings.
        updateRimaAuthentication();
        form.querySelectorAll('[data-settings-group]').forEach(group => {
            group.hidden = !Array.from(group.querySelectorAll('[data-services]')).some(field => !field.hidden);
        });
        const direct = service.value === 'Tax';
        form.querySelector('[data-field-label="CertificateName"]').textContent = direct ? 'نام گواهی' : 'نام کاربری سرویس';
        form.querySelector('[data-field-label="PASSWORD"]').textContent = direct ? 'رمز گواهی / توکن' : 'رمز عبور سرویس';
        form.querySelector('[data-field-label="FILE_KEY_PRIVATE"]').textContent = direct ? 'مسیر فایل کلید خصوصی روی سرور' : 'توکن سرویس';
    }
    service.addEventListener('change', updateService);
    rimaApiKey.addEventListener('input', updateRimaAuthentication);
    rimaApiKey.addEventListener('change', updateRimaAuthentication);
    updateService();
    window.addEventListener('pageshow', () => { updateService(); });
    document.addEventListener('visibilitychange', () => { if (document.hidden) revealButtons.forEach(mask); });

    const omidTest = document.getElementById('testOmid');
    const omidResult = document.getElementById('omidTestResult');
    let omidRevision = 0;
    let omidRequest;
    function clearOmidResult() {
        omidRevision++;
        omidResult.hidden = true;
        if (omidRequest) omidRequest.abort();
    }
    document.getElementById('sendingPanel').addEventListener('input', clearOmidResult);
    service.addEventListener('change', clearOmidResult);
    window.addEventListener('pageshow', clearOmidResult);
    omidTest.addEventListener('click', async () => {
        if (service.value !== 'Omid') return;
        const revision = ++omidRevision;
        omidTest.disabled = true;
        omidTest.setAttribute('aria-busy', 'true');
        omidResult.hidden = false;
        omidResult.className = 'settings-test-result';
        omidResult.textContent = 'در حال بررسی ارتباط و ورود به امید…';
        const data = new FormData(form);
        for (const key of Array.from(data.keys())) {
            if (key.startsWith('Values[') && key !== 'Values[ServiceType]' && !key.startsWith('Values[OMID_')) data.delete(key);
        }
        omidRequest = new AbortController();
        const timer = setTimeout(() => omidRequest.abort(), 24000);
        try {
            const response = await fetch(form.dataset.omidTestUrl, { method: 'POST', body: data, credentials: 'same-origin', signal: omidRequest.signal });
            const contentType = response.headers.get('content-type') || '';
            if (!contentType.includes('application/json')) throw new Error('invalid-response');
            const body = await response.json();
            if (revision !== omidRevision) return;
            omidResult.className = 'settings-test-result ' + (body.Success ? 'is-success' : 'is-error');
            omidResult.textContent = body.Message || 'تست ارتباط با امید ناموفق بود.';
        } catch (error) {
            if (revision !== omidRevision) return;
            omidResult.className = 'settings-test-result is-error';
            omidResult.textContent = error.name === 'AbortError' ? 'مهلت تست ارتباط با امید پایان یافت.' : 'پاسخ تست دریافت نشد؛ اتصال برنامه را بررسی کنید.';
        } finally {
            clearTimeout(timer);
            omidRequest = null;
            omidTest.disabled = false;
            omidTest.removeAttribute('aria-busy');
        }
    });
}());
