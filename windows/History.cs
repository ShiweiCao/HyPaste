using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Security.Cryptography;
using System.Text;

namespace HyPasteWindows
{
    [DataContract]
    public sealed class Clip
    {
        [DataMember] public string Id = Guid.NewGuid().ToString("N");
        [DataMember] public string Kind;
        [DataMember] public string Text;
        [DataMember] public byte[] Picture;
        [DataMember] public string[] Files;
        [DataMember] public string Source;
        [DataMember] public DateTime Captured = DateTime.UtcNow;
        [DataMember] public bool Favorite;
        [DataMember] public bool Hidden;
        [DataMember] public string Note;
        public string PreviewText { get { return Kind == "Image" ? "图片" : Kind == "Files" ? string.Join(Environment.NewLine, Files ?? new string[0]) : Text ?? ""; } }
        public int Bytes { get { return (Picture == null ? 0 : Picture.Length) + Encoding.UTF8.GetByteCount(PreviewText); } }
        public string Fingerprint()
        {
            // Length-prefix file names to avoid ambiguous concatenation.
            using (var stream = new MemoryStream())
            using (var writer = new BinaryWriter(stream, Encoding.UTF8))
            using (var sha = SHA256.Create())
            {
                writer.Write(Kind ?? "");
                if (Kind == "Image") writer.Write(Picture ?? new byte[0]);
                else if (Kind == "Files") foreach (var f in Files ?? new string[0]) writer.Write(f);
                else writer.Write(Text ?? "");
                writer.Flush();
                return Convert.ToBase64String(sha.ComputeHash(stream.ToArray()));
            }
        }
        public override string ToString()
        {
            string s = PreviewText.Replace("\r", " ").Replace("\n", " ");
            if (s.Length > 75) s = s.Substring(0, 75) + "…";
            return (Favorite ? "★  " : "     ") + s;
        }
    }

    public sealed class History
    {
        public const int MaxCount = 150;
        public const int MaxBytes = 36 * 1024 * 1024;
        public readonly List<Clip> Items = new List<Clip>();
        public void Add(Clip item)
        {
            if (item == null || item.Bytes > MaxBytes) return;
            var fp = item.Fingerprint();
            var previous = Items.FirstOrDefault(x => x.Fingerprint() == fp);
            if (previous != null)
            {
                item.Id = previous.Id;
                item.Favorite = previous.Favorite;
                item.Hidden = previous.Hidden;
                item.Note = previous.Note;
                Items.Remove(previous);
            }
            Items.Insert(0, item);
            while (Items.Count > MaxCount || Items.Sum(x => (long)x.Bytes) > MaxBytes)
            {
                int i = Items.FindLastIndex(x => !x.Favorite);
                Items.RemoveAt(i < 0 ? Items.Count - 1 : i);
            }
        }
        public IEnumerable<Clip> Search(string query, string kind, string source, bool favorites, bool showHidden)
        {
            query = query ?? "";
            return Items.Where(x => (showHidden || !x.Hidden) &&
                (!favorites || x.Favorite) && (kind == "All" || x.Kind == kind) &&
                (string.IsNullOrWhiteSpace(source) || (x.Source ?? "").IndexOf(source, StringComparison.OrdinalIgnoreCase) >= 0) &&
                (string.IsNullOrWhiteSpace(query) ||
                    (x.PreviewText + "\n" + x.Note + "\n" + x.Source).IndexOf(query, StringComparison.OrdinalIgnoreCase) >= 0))
                .OrderByDescending(x => x.Favorite).ThenByDescending(x => x.Captured);
        }
        public static byte[] Serialize(List<Clip> items)
        {
            using (var s = new MemoryStream())
            {
                new DataContractJsonSerializer(typeof(List<Clip>)).WriteObject(s, items);
                return s.ToArray();
            }
        }
        public static List<Clip> Deserialize(byte[] data)
        {
            using (var s = new MemoryStream(data))
                return (List<Clip>)new DataContractJsonSerializer(typeof(List<Clip>)).ReadObject(s);
        }
    }

    // DPAPI encrypts with the current Windows account; no plaintext history file.
    internal static class LocalVault
    {
        [StructLayout(LayoutKind.Sequential)] private struct Blob { public int Size; public IntPtr Data; }
        [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool CryptProtectData(ref Blob input, string description, IntPtr entropy, IntPtr reserved, IntPtr prompt, int flags, out Blob output);
        [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
        private static extern bool CryptUnprotectData(ref Blob input, IntPtr description, IntPtr entropy, IntPtr reserved, IntPtr prompt, int flags, out Blob output);
        [DllImport("kernel32.dll")] private static extern IntPtr LocalFree(IntPtr mem);
        private const int NoUi = 1;
        internal static byte[] Transform(byte[] bytes, bool encrypt)
        {
            Blob input = new Blob { Size = bytes.Length, Data = Marshal.AllocHGlobal(bytes.Length) };
            Blob output = new Blob();
            try
            {
                Marshal.Copy(bytes, 0, input.Data, bytes.Length);
                bool ok = encrypt ? CryptProtectData(ref input, "HyPaste Windows history", IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, NoUi, out output)
                    : CryptUnprotectData(ref input, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, NoUi, out output);
                if (!ok) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
                byte[] result = new byte[output.Size];
                Marshal.Copy(output.Data, result, 0, output.Size);
                return result;
            }
            finally
            {
                // Zero the unmanaged buffers before returning them.
                for (int i = 0; i < input.Size; i++) Marshal.WriteByte(input.Data, i, 0);
                Marshal.FreeHGlobal(input.Data);
                if (output.Data != IntPtr.Zero)
                {
                    for (int i = 0; i < output.Size; i++) Marshal.WriteByte(output.Data, i, 0);
                    LocalFree(output.Data);
                }
            }
        }
        internal static void Save(string path, List<Clip> entries)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path));
            var raw = History.Serialize(entries);
            try
            {
                var encrypted = Transform(raw, true);
                string temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
                try
                {
                    File.WriteAllBytes(temp, encrypted);
                    if (File.Exists(path)) File.Replace(temp, path, null);
                    else File.Move(temp, path);
                }
                finally { if (File.Exists(temp)) File.Delete(temp); }
            }
            finally { Array.Clear(raw, 0, raw.Length); }
        }
        internal static List<Clip> Load(string path)
        {
            if (!File.Exists(path)) return new List<Clip>();
            if (new FileInfo(path).Length > 180L * 1024 * 1024) throw new IOException("历史文件超过安全大小限制。");
            var raw = Transform(File.ReadAllBytes(path), false);
            try { return History.Deserialize(raw); }
            finally { Array.Clear(raw, 0, raw.Length); }
        }
    }
}
