using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;
using TaxWebAppCore8.Models;

namespace TaxWebAppCore8.BI;

public sealed class SystemLogReader(string directory)
{
    private static readonly Regex EntryStart = new(@"^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2},\d{3})", RegexOptions.Compiled);
    private static readonly Regex LevelStart = new(@"^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2},\d{3}\s+(?:\[[^\]]+\]\s+)?(?<level>INFO|INFORMATION|ERROR|FATAL|WARN|WARNING|DEBUG|TRACE)\s+(?:-|\|)", RegexOptions.Compiled | RegexOptions.IgnoreCase);
    public static bool ValidLevel(string? level) => level is null or "" or "Information" or "Error" or "Warning" or "Debug" or "Unknown";

    public SystemLogsPageModel Read(string? fileName, string? level)
    {
        if (!ValidLevel(level)) throw new ArgumentException("Invalid log level.", nameof(level));
        var model = new SystemLogsPageModel { SelectedFileName = fileName, SelectedLevel = level ?? "" };
        if (!Directory.Exists(directory)) return model;
        List<FileInfo> files;
        try
        {
            files = new DirectoryInfo(directory).EnumerateFiles("*.txt", SearchOption.TopDirectoryOnly)
                .Where(file => (file.Attributes & FileAttributes.ReparsePoint) == 0)
                .OrderByDescending(file => file.LastWriteTime).ToList();
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { return model; }
        model.Files = files.Select(file => new SystemLogFileModel { FileName = file.Name, LastWriteTime = file.LastWriteTime }).ToList();
        IEnumerable<FileInfo> selectedFiles = files.Take(30);
        if (!string.IsNullOrWhiteSpace(fileName))
            selectedFiles = new[] { files.FirstOrDefault(file => string.Equals(file.Name, fileName, StringComparison.OrdinalIgnoreCase))
                ?? throw new ArgumentException("Invalid log file.", nameof(fileName)) };
        // Filter before limiting the result, so information entries do not hide errors.
        model.Entries = selectedFiles.SelectMany(ReadEntries)
            .Where(entry => string.IsNullOrEmpty(level) || entry.Level == level)
            .OrderByDescending(entry => entry.Timestamp).Take(300).ToList();
        return model;
    }

    private static List<SystemLogEntryModel> ReadEntries(FileInfo file)
    {
        var entries = new List<SystemLogEntryModel>();
        var lastLines = new Queue<string>();
        try
        {
            using var stream = new FileStream(file.FullName, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            using var reader = new StreamReader(stream, Encoding.UTF8, detectEncodingFromByteOrderMarks: true);
            while (reader.ReadLine() is { } line)
            {
                lastLines.Enqueue(line);
                if (lastLines.Count > 3000) lastLines.Dequeue();
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { return entries; }

        StringBuilder? current = null;
        DateTime currentTime = default;
        var currentLevel = "Unknown";
        void AddCurrent()
        {
            if (current != null) entries.Add(new SystemLogEntryModel
                { Timestamp = currentTime, FileName = file.Name, Level = currentLevel, Text = current.ToString() });
        }
        foreach (var line in lastLines)
        {
            var start = EntryStart.Match(line);
            if (start.Success && DateTime.TryParseExact(start.Groups[1].Value, "yyyy-MM-dd HH:mm:ss,fff", CultureInfo.InvariantCulture,
                DateTimeStyles.None, out var timestamp))
            {
                AddCurrent();
                currentTime = timestamp;
                currentLevel = LevelStart.Match(line).Groups["level"].Value.ToUpperInvariant() switch
                {
                    "INFO" or "INFORMATION" => "Information",
                    "ERROR" or "FATAL" => "Error",
                    "WARN" or "WARNING" => "Warning",
                    "DEBUG" or "TRACE" => "Debug",
                    _ => "Unknown"
                };
                current = new StringBuilder(line);
            }
            else current?.AppendLine().Append(line);
        }
        AddCurrent();
        return entries;
    }
}
