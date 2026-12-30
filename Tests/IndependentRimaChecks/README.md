# Independent Rima database checks

This fixture creates two disposable databases named `Codex_IndependentSales_<guid>` and `Codex_IndependentTax_<guid>`, and uses a loopback fake Rima API. It reads only the SQL connection credentials from the supplied local configuration file. It never uses the production catalog as a test database and never contacts the configured real Rima API.

Run from the repository root in PowerShell:

```powershell
dotnet build Tests/IndependentRimaChecks/IndependentRimaChecks.csproj
$fixtureConfiguration = (Resolve-Path TaxWebAppCore8/appsettings.json).Path
dotnet Tests/IndependentRimaChecks/bin/Debug/net8.0/IndependentRimaChecks.dll --configuration $fixtureConfiguration
```

The SQL account must be able to create and remove disposable databases. Database cleanup checks the generated name prefixes and GUIDs before dropping anything. SQL credentials are not supplied as command-line values or printed.

The checks cover classic routing, missing/equal connection rejection, separate service and SQL bridge instances, ADO/EF destinations, sales-only store reads, prepared invoice reads, numeric unit mapping, settings family, fake API authentication, send/inquiry persistence, send reservations, pending/accepted exclusion, final-failure retry, and imported history protection. Inquiry cases include pending visibility, response details after reloading, persisted HTTP errors with inquiry retry, send errors without receipts, and missing-reference rows. Sales state/schema preservation, absence of copied sales tables, persistence failure without fallback, and return to the original classic service/bridge are also verified. The current run reports 56 checks.

Completed verification: 26 checks passed, both disposable databases removed. Customer settings validation also passed in `Tests/SystemToolsAccessChecks`. The main application compiled successfully; existing dependency/analyzer warnings remain. On this machine, the test restore used existing local package caches after online NuGet authentication failed; package references and signature verification settings were not changed.
