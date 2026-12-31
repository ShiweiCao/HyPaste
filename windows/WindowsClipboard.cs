using System;
using System.Collections.Specialized;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace HyPasteWindows
{
    internal static class Native
    {
        internal const int ClipboardUpdate = 0x031D, Hotkey = 0x0312;
        internal const uint NoRepeat = 0x4000, Control = 2, Shift = 4, Alt = 1;
        [DllImport("user32.dll", SetLastError=true)] internal static extern bool AddClipboardFormatListener(IntPtr hwnd);
        [DllImport("user32.dll")] internal static extern bool RemoveClipboardFormatListener(IntPtr hwnd);
        [DllImport("user32.dll", SetLastError=true)] internal static extern bool RegisterHotKey(IntPtr hwnd, int id, uint modifiers, uint vk);
        [DllImport("user32.dll")] internal static extern bool UnregisterHotKey(IntPtr hwnd, int id);
        [DllImport("user32.dll")] internal static extern uint GetClipboardSequenceNumber();
        [DllImport("user32.dll")] internal static extern IntPtr GetClipboardOwner();
        [DllImport("user32.dll")] internal static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] internal static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
        [DllImport("user32.dll")] internal static extern bool SetForegroundWindow(IntPtr hwnd);
        [DllImport("user32.dll")] internal static extern bool IsWindow(IntPtr hwnd);
        internal static string Source()
        {
            IntPtr window = GetClipboardOwner();
            if (window == IntPtr.Zero) window = GetForegroundWindow();
            uint id;
            if (window == IntPtr.Zero || GetWindowThreadProcessId(window, out id) == 0) return "";
            try { using (var p = Process.GetProcessById((int)id)) return p.ProcessName; }
            catch { return ""; }
        }
    }
    internal static class WindowsClipboard
    {
        internal static readonly string[] DefaultExcluded = { "1password", "keepass", "keepassxc", "bitwarden", "credentialuibroker", "logonui", "lastpass", "dashlane", "hyPaste.windows" };
        internal static bool Excluded(string source, string[] extra)
        {
            if (string.IsNullOrWhiteSpace(source)) return true;
            return DefaultExcluded.Concat(extra).Any(p => string.Equals(p.Trim(), source, StringComparison.OrdinalIgnoreCase));
        }
        internal static bool OptOut(IDataObject data)
        {
            if (data.GetDataPresent("ExcludeClipboardContentFromMonitorProcessing", false)) return true;
            foreach (string f in new [] { "CanIncludeInClipboardHistory", "CanUploadToCloudClipboard" })
            {
                if (!data.GetDataPresent(f, false)) continue;
                object val = data.GetData(f, false);
                if (val is int) { if ((int)val == 0) return true; }
                else if (val is byte[]) { var b = (byte[])val; if (b.Length < 4 || BitConverter.ToInt32(b, 0) == 0) return true; }
                else if (val is MemoryStream)
                {
                    var b = ((MemoryStream)val).ToArray();
                    if (b.Length < 4 || BitConverter.ToInt32(b, 0) == 0) return true;
                }
                else return true;
            }
            return false;
        }
        internal static Clip Read(string source)
        {
            IDataObject data = Clipboard.GetDataObject();
            if (data == null || OptOut(data)) return null;
            var item = new Clip { Source = source };
            if (data.GetDataPresent(DataFormats.FileDrop, false))
            {
                var files = data.GetData(DataFormats.FileDrop, false) as string[];
                if (files == null || files.Length == 0 || files.Length > 1000) return null;
                item.Kind = "Files"; item.Files = files;
            }
            else if (data.GetDataPresent(DataFormats.UnicodeText, false))
            {
                var text = data.GetData(DataFormats.UnicodeText, false) as string;
                if (string.IsNullOrEmpty(text) || text.Length > 256 * 1024) return null;
                item.Kind = Uri.IsWellFormedUriString(text.Trim(), UriKind.Absolute) &&
                    (text.Trim().StartsWith("http://", StringComparison.OrdinalIgnoreCase) || text.Trim().StartsWith("https://", StringComparison.OrdinalIgnoreCase)) ? "Link" : "Text";
                item.Text = text;
            }
            else if (data.GetDataPresent(DataFormats.Bitmap, true))
            {
                using (var image = data.GetData(DataFormats.Bitmap, true) as Image)
                {
                    if (image == null || (long)image.Width * image.Height > 12000000) return null;
                    using (var stream = new MemoryStream())
                    {
                        image.Save(stream, ImageFormat.Png);
                        if (stream.Length > 12 * 1024 * 1024) return null;
                        item.Picture = stream.ToArray(); item.Kind = "Image";
                    }
                }
            }
            else return null;
            return item;
        }
        internal static void Write(Clip clip)
        {
            var data = new DataObject();
            // Do not duplicate our history into Windows clipboard history or cloud sync.
            data.SetData("CanIncludeInClipboardHistory", false, new MemoryStream(new byte[4]));
            data.SetData("CanUploadToCloudClipboard", false, new MemoryStream(new byte[4]));
            if (clip.Kind == "Files")
            {
                var files = new StringCollection();
                files.AddRange(clip.Files); data.SetFileDropList(files);
                Clipboard.SetDataObject(data, true, 5, 80);
            }
            else if (clip.Kind == "Image")
            {
                using (var stream = new MemoryStream(clip.Picture))
                using (var image = Image.FromStream(stream))
                using (var bitmap = new Bitmap(image))
                {
                    data.SetImage(bitmap); Clipboard.SetDataObject(data, true, 5, 80);
                }
            }
            else
            {
                data.SetText(clip.Text ?? "", TextDataFormat.UnicodeText);
                Clipboard.SetDataObject(data, true, 5, 80);
            }
        }
    }
}
