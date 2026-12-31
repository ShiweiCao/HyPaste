using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Threading;
using System.Windows.Forms;
using System.Runtime.InteropServices;

namespace HyPasteWindows
{
    internal static class Program
    {
        [STAThread]
        private static void Main(string[] args)
        {
            if (args.Contains("--self-test"))
            {
                SelfTest();
                return;
            }
            bool fresh;
            using (var instance = new Mutex(true, @"Local\HyPaste.Windows.Clipboard", out fresh))
            {
                if (!fresh) { MessageBox.Show("轻贴 Windows 已在系统托盘运行。", "轻贴"); return; }
                Application.EnableVisualStyles();
                Application.SetCompatibleTextRenderingDefault(false);
                Application.Run(new MainWindow());
            }
        }

        private static void Assert(bool condition, string description)
        {
            if (!condition) throw new InvalidOperationException(description);
        }
        private static void SelfTest()
        {
            // Synthetic values only. Never access or change the OS clipboard.
            var h = new History();
            var first = new Clip { Kind = "Text", Text = "Alpha – 中文", Source = "synthetic", Favorite = true, Note = "sample", Hidden = true };
            h.Add(first);
            h.Add(new Clip { Kind = "Text", Text = first.Text, Source = "test" });
            Assert(h.Items.Count == 1 && h.Items[0].Favorite && h.Items[0].Hidden && h.Items[0].Note == "sample", "dedup metadata");
            Assert(!h.Search("中文", "All", "", false, false).Any(), "hidden");
            Assert(h.Search("中文", "Text", "test", true, true).Count() == 1, "search");
            var raw = History.Serialize(h.Items);
            Assert(History.Deserialize(raw)[0].Text == first.Text, "serialization");
            var cipher = LocalVault.Transform(raw, true);
            Assert(!cipher.SequenceEqual(raw) && LocalVault.Transform(cipher, false).SequenceEqual(raw), "DPAPI roundtrip");
            Assert(WindowsClipboard.Excluded("KeePass", new string[0]), "default exclusion");
            Assert(WindowsClipboard.Excluded("custom", new [] { "custom" }), "custom exclusion");
            var obj = new DataObject();
            obj.SetData("CanIncludeInClipboardHistory", false, new MemoryStream(new byte[4]));
            Assert(WindowsClipboard.OptOut(obj), "privacy marker");
            for (int i = 0; i < History.MaxCount + 3; i++) h.Add(new Clip { Kind = "Text", Text = "test-" + i });
            Assert(h.Items.Count == History.MaxCount && h.Items.Any(x => x.Id == first.Id), "bounded history");
        }
    }

    internal sealed class MainWindow : Form
    {
        private readonly History history = new History();
        private readonly ListBox entries = new ListBox();
        private readonly TextBox search = new TextBox(), source = new TextBox(), preview = new TextBox(), note = new TextBox(), exclusions = new TextBox();
        private readonly ComboBox kinds = new ComboBox();
        private readonly CheckBox favorites = new CheckBox(), reveal = new CheckBox(), persistence = new CheckBox();
        private readonly PictureBox picture = new PictureBox();
        private readonly Label status = new Label(), selectedInfo = new Label();
        private readonly Button capture = new Button();
        private readonly NotifyIcon tray = new NotifyIcon();
        private readonly System.Windows.Forms.Timer captureTimer = new System.Windows.Forms.Timer();
        private readonly Queue<string> pasteQueue = new Queue<string>();
        private readonly string storePath = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "HyPasteWindows", "history.dpapi");
        private bool recording, exiting, rebuilding, listener, showHotkey, nextHotkey;
        private uint lastSequence;
        private int retries;
        private static readonly Color Ink = Color.FromArgb(32, 43, 52), Paper = Color.FromArgb(247, 248, 246), Teal = Color.FromArgb(28, 109, 102);

        internal MainWindow()
        {
            Text = "轻贴 Windows · 剪贴板";
            StartPosition = FormStartPosition.CenterScreen;
            MinimumSize = new Size(820, 540);
            Size = new Size(1020, 700);
            Font = new Font("Segoe UI", 10);
            BackColor = Paper;
            ForeColor = Ink;
            BuildUi();
            tray.Icon = SystemIcons.Application;
            tray.Text = "轻贴 Windows · 已暂停";
            tray.Visible = true;
            var menu = new ContextMenuStrip();
            menu.Items.Add("打开轻贴", null, delegate { OpenPanel(); });
            menu.Items.Add("开始 / 暂停记录", null, delegate { ToggleCapture(); });
            menu.Items.Add("队列：复制下一条", null, delegate { CopyNext(); });
            menu.Items.Add("退出", null, delegate { exiting = true; Close(); });
            tray.ContextMenuStrip = menu;
            tray.DoubleClick += delegate { OpenPanel(); };
            captureTimer.Interval = 110;
            captureTimer.Tick += delegate { captureTimer.Stop(); ReadUpdate(); };
            Shown += delegate
            {
                lastSequence = Native.GetClipboardSequenceNumber();
                SetStatus("默认暂停 · 点击「开始记录」后，仅记录新的剪贴板内容。");
                if (!listener) SetStatus("剪贴板监听注册失败，不能开始记录。");
                else if (!showHotkey || !nextHotkey) SetStatus("部分快捷键被其他程序占用；仍可使用窗口或托盘。");
            };
        }

        private Button Action(string title, Action callback, bool accent = false)
        {
            var b = new Button { Text = title, AutoSize = true, Padding = new Padding(8, 3, 8, 3), FlatStyle = FlatStyle.Flat, Margin = new Padding(4) };
            b.FlatAppearance.BorderColor = Color.FromArgb(205, 215, 212);
            b.BackColor = accent ? Teal : Color.White;
            b.ForeColor = accent ? Color.White : Ink;
            b.Click += delegate { callback(); };
            return b;
        }
        private static Label Caption(string text) { return new Label { Text = text, AutoSize = true, Margin = new Padding(5, 10, 5, 4) }; }
        private void BuildUi()
        {
            var layout = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 6, Padding = new Padding(14), BackColor = Paper };
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            Controls.Add(layout);
            var header = new FlowLayoutPanel { Dock = DockStyle.Fill, AutoSize = true, WrapContents = true };
            header.Controls.Add(new Label { Text = "轻贴  /  WINDOWS", Font = new Font("Segoe UI", 17, FontStyle.Bold), AutoSize = true, ForeColor = Teal, Margin = new Padding(4, 6, 20, 6) });
            capture.Text = "开始记录"; capture.AutoSize = true; capture.BackColor = Teal; capture.ForeColor = Color.White; capture.FlatStyle = FlatStyle.Flat; capture.Padding = new Padding(9, 3, 9, 3);
            capture.Click += delegate { ToggleCapture(); }; header.Controls.Add(capture);
            persistence.Text = "加密保存历史"; persistence.AutoSize = true; persistence.Margin = new Padding(8, 12, 6, 4);
            persistence.CheckedChanged += delegate { TogglePersistence(); }; header.Controls.Add(persistence);
            header.Controls.Add(Action("隐藏到托盘", delegate { Hide(); }));
            layout.Controls.Add(header);
            var privacy = new FlowLayoutPanel { Dock = DockStyle.Fill, AutoSize = true, WrapContents = true };
            privacy.Controls.Add(Caption("排除应用（进程名，逗号分隔）"));
            exclusions.Width = 280; exclusions.Margin = new Padding(4, 6, 8, 4);
            privacy.Controls.Add(exclusions);
            privacy.Controls.Add(Caption("密码管理器默认排除；复制敏感信息前请暂停。"));
            layout.Controls.Add(privacy);
            var filters = new FlowLayoutPanel { Dock = DockStyle.Fill, AutoSize = true, WrapContents = true };
            filters.Controls.Add(Caption("搜索")); search.Width = 230; search.Margin = new Padding(4, 6, 8, 4); filters.Controls.Add(search);
            filters.Controls.Add(Caption("来源")); source.Width = 110; source.Margin = new Padding(4, 6, 8, 4); filters.Controls.Add(source);
            kinds.DropDownStyle = ComboBoxStyle.DropDownList; kinds.Items.AddRange(new object[]{"全部", "文字", "链接", "图片", "文件"}); kinds.SelectedIndex = 0; kinds.Width = 100; kinds.Margin = new Padding(4, 6, 8, 4); filters.Controls.Add(kinds);
            favorites.Text = "仅收藏"; favorites.AutoSize = true; favorites.Margin = new Padding(6, 10, 4, 4); filters.Controls.Add(favorites);
            reveal.Text = "显示隐藏项"; reveal.AutoSize = true; reveal.Margin = new Padding(6, 10, 4, 4); filters.Controls.Add(reveal);
            layout.Controls.Add(filters);
            search.TextChanged += delegate { RefreshItems(); }; source.TextChanged += delegate { RefreshItems(); }; kinds.SelectedIndexChanged += delegate { RefreshItems(); };
            favorites.CheckedChanged += delegate { RefreshItems(); }; reveal.CheckedChanged += delegate { if (!reveal.Checked) pasteQueue.Clear(); RefreshItems(); };
            var split = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 1, BackColor = Color.White };
            split.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 42)); split.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 58));
            entries.Dock = DockStyle.Fill; entries.SelectionMode = SelectionMode.MultiExtended; entries.Font = new Font("Segoe UI", 11);
            entries.BorderStyle = BorderStyle.FixedSingle;
            entries.SelectedIndexChanged += delegate { if (!rebuilding) ShowSelected(); };
            entries.DoubleClick += delegate { CopySelected(); };
            entries.KeyDown += delegate(object sender, KeyEventArgs e) { if (e.KeyCode == Keys.Enter) { e.SuppressKeyPress = true; CopySelected(); } };
            split.Controls.Add(entries, 0, 0);
            var right = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 3, Padding = new Padding(9), BackColor = Color.White };
            right.RowStyles.Add(new RowStyle(SizeType.AutoSize)); right.RowStyles.Add(new RowStyle(SizeType.Percent, 100)); right.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            selectedInfo.AutoSize = true; selectedInfo.ForeColor = Teal; selectedInfo.Text = "内容预览"; right.Controls.Add(selectedInfo);
            var previewHost = new Panel { Dock = DockStyle.Fill };
            preview.Multiline = true; preview.ReadOnly = true; preview.ScrollBars = ScrollBars.Vertical; preview.Dock = DockStyle.Fill; preview.BorderStyle = BorderStyle.None; preview.BackColor = Color.White;
            picture.Dock = DockStyle.Fill; picture.SizeMode = PictureBoxSizeMode.Zoom; picture.BackColor = Color.FromArgb(240, 243, 242); picture.Visible = false;
            previewHost.Controls.Add(preview); previewHost.Controls.Add(picture); right.Controls.Add(previewHost);
            var noteRow = new FlowLayoutPanel { AutoSize = true, Dock = DockStyle.Fill };
            noteRow.Controls.Add(Caption("标签 / 备注")); note.Width = 210; noteRow.Controls.Add(note);
            noteRow.Controls.Add(Action("保存备注", SaveNote)); right.Controls.Add(noteRow);
            split.Controls.Add(right, 1, 0); layout.Controls.Add(split);
            var actions = new FlowLayoutPanel { Dock = DockStyle.Fill, AutoSize = true, WrapContents = true };
            actions.Controls.Add(Action("复制选中", CopySelected, true)); actions.Controls.Add(Action("合并复制", MergeSelected)); actions.Controls.Add(Action("加入队列", QueueSelected)); actions.Controls.Add(Action("复制下一条", CopyNext));
            actions.Controls.Add(Action("收藏 / 取消", ToggleFavorite)); actions.Controls.Add(Action("隐藏 / 显示", ToggleHidden)); actions.Controls.Add(Action("删除选中", DeleteSelected)); actions.Controls.Add(Action("清空历史", ClearHistory));
            layout.Controls.Add(actions);
            status.Dock = DockStyle.Fill; status.AutoSize = true; status.Padding = new Padding(4); status.ForeColor = Teal; layout.Controls.Add(status);
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            listener = Native.AddClipboardFormatListener(Handle);
            showHotkey = Native.RegisterHotKey(Handle, 1, Native.Control | Native.Shift | Native.NoRepeat, (uint)Keys.V);
            nextHotkey = Native.RegisterHotKey(Handle, 2, Native.Control | Native.Alt | Native.NoRepeat, (uint)Keys.V);
        }
        protected override void OnHandleDestroyed(EventArgs e)
        {
            if (listener) Native.RemoveClipboardFormatListener(Handle);
            if (showHotkey) Native.UnregisterHotKey(Handle, 1);
            if (nextHotkey) Native.UnregisterHotKey(Handle, 2);
            base.OnHandleDestroyed(e);
        }
        protected override void WndProc(ref Message m)
        {
            if (m.Msg == Native.ClipboardUpdate && recording)
            {
                retries = 0; captureTimer.Stop(); captureTimer.Start();
            }
            else if (m.Msg == Native.Hotkey)
            {
                if (m.WParam.ToInt32() == 1) OpenPanel();
                else if (m.WParam.ToInt32() == 2) CopyNext();
            }
            base.WndProc(ref m);
        }
        private void OpenPanel() { Show(); WindowState = FormWindowState.Normal; Activate(); search.Focus(); }
        private void SetStatus(string text) { status.Text = text + "    ·  Ctrl+Shift+V 打开 / Ctrl+Alt+V 队列"; }
        private void ToggleCapture()
        {
            if (!listener) { SetStatus("无法注册剪贴板监听。"); return; }
            recording = !recording;
            captureTimer.Stop(); lastSequence = Native.GetClipboardSequenceNumber();
            capture.Text = recording ? "暂停记录" : "开始记录";
            tray.Text = recording ? "轻贴 Windows · 记录中" : "轻贴 Windows · 已暂停";
            if (!recording) pasteQueue.Clear();
            SetStatus(recording ? "记录中（仅本机）" : "已暂停，不读取新的剪贴板内容");
        }
        private void ReadUpdate()
        {
            if (!recording) return;
            uint seq = Native.GetClipboardSequenceNumber();
            if (seq == lastSequence) return;
            try
            {
                string app = Native.Source();
                if (WindowsClipboard.Excluded(app, exclusions.Text.Split(','))) { lastSequence = seq; return; }
                Clip clip = WindowsClipboard.Read(app);
                // The clipboard may have changed while decoding a payload.
                if (Native.GetClipboardSequenceNumber() != seq) { retries = 0; captureTimer.Start(); return; }
                lastSequence = seq;
                if (clip == null) return;
                history.Add(clip); RefreshItems(); SaveIfEnabled();
            }
            catch (ExternalException)
            {
                if (++retries <= 4) captureTimer.Start();
                else { lastSequence = seq; SetStatus("剪贴板暂时被其他应用占用，已跳过本条。"); }
            }
            catch (Exception) { lastSequence = seq; SetStatus("剪贴板格式无法读取，已跳过本条。"); }
        }
        private Clip[] Selection() { return entries.SelectedItems.Cast<Clip>().ToArray(); }
        private void RefreshItems()
        {
            var selected = new HashSet<string>(Selection().Select(x => x.Id));
            string kind = new [] {"All","Text","Link","Image","Files"}[Math.Max(0,kinds.SelectedIndex)];
            rebuilding = true;
            entries.BeginUpdate();
            try
            {
                entries.Items.Clear();
                entries.Items.AddRange(history.Search(search.Text, kind, source.Text, favorites.Checked, reveal.Checked).Cast<object>().ToArray());
                for (int i = 0; i < entries.Items.Count; i++) if (selected.Contains(((Clip)entries.Items[i]).Id)) entries.SetSelected(i, true);
            }
            finally { entries.EndUpdate(); rebuilding = false; }
            ShowSelected();
        }
        private void ShowSelected()
        {
            var s = Selection();
            if (picture.Image != null) { picture.Image.Dispose(); picture.Image = null; }
            picture.Visible = false; preview.Visible = true; note.Text = ""; preview.Text = "";
            if (s.Length == 0) { selectedInfo.Text = history.Items.Count + " 条记录 · 选择内容查看"; return; }
            Clip c = s[0]; selectedInfo.Text = c.Kind + " · " + c.Source + " · " + c.Captured.ToLocalTime().ToString("MM-dd HH:mm:ss") + (c.Hidden ? " · 隐藏项" : "") + (s.Length > 1 ? " · 选中 " + s.Length + " 条" : "");
            note.Text = c.Note ?? "";
            if (c.Kind == "Image" && c.Picture != null)
            {
                try { using (var ms = new MemoryStream(c.Picture)) using (var image = Image.FromStream(ms)) picture.Image = new Bitmap(image); picture.Visible = true; preview.Visible = false; }
                catch { preview.Text = "图片无法预览。"; }
            }
            else preview.Text = c.PreviewText;
        }
        private void Write(Clip c)
        {
            try
            {
                WindowsClipboard.Write(c);
                lastSequence = Native.GetClipboardSequenceNumber(); captureTimer.Stop();
                SetStatus("已复制，请返回目标应用按 Ctrl+V 粘贴。");
            }
            catch (Exception) { SetStatus("暂时无法写入剪贴板，请重试。"); }
        }
        private void CopySelected() { var s = Selection(); if (s.Length == 1) Write(s[0]); else if (s.Length > 1) SetStatus("多选时请使用合并复制或队列。"); }
        private void MergeSelected()
        {
            var s = Selection();
            if (s.Length == 0 || s.Any(x => x.Kind != "Text" && x.Kind != "Link")) { SetStatus("合并复制只支持文字和链接。"); return; }
            Write(new Clip { Kind = "Text", Text = string.Join(Environment.NewLine, s.Select(x => x.Text)) });
        }
        private void QueueSelected()
        {
            pasteQueue.Clear(); foreach (var c in Selection()) pasteQueue.Enqueue(c.Id);
            SetStatus("队列有 " + pasteQueue.Count + " 条，按 Ctrl+Alt+V 复制下一条。");
        }
        private void CopyNext()
        {
            while (pasteQueue.Count > 0)
            {
                string id = pasteQueue.Peek();
                Clip item = history.Items.FirstOrDefault(x => x.Id == id && (!x.Hidden || reveal.Checked));
                if (item == null) { pasteQueue.Dequeue(); continue; }
                try
                {
                    WindowsClipboard.Write(item); lastSequence = Native.GetClipboardSequenceNumber(); captureTimer.Stop(); pasteQueue.Dequeue();
                    SetStatus("已复制队列下一条，剩余 " + pasteQueue.Count + " 条，请按 Ctrl+V。");
                    if (!Visible) tray.ShowBalloonTip(1000, "轻贴 Windows", "已复制队列下一条，剩余 " + pasteQueue.Count + " 条。", ToolTipIcon.Info);
                }
                catch (Exception) { SetStatus("队列复制失败，未移除本条。请重试。"); }
                return;
            }
            SetStatus("队列为空。");
        }
        private void SaveNote() { if (Selection().Length != 1) return; Selection()[0].Note = note.Text.Length > 1000 ? note.Text.Substring(0,1000) : note.Text; RefreshItems(); SaveIfEnabled(); }
        private void ToggleFavorite() { var s = Selection(); bool val = s.Any(c => !c.Favorite); foreach (var c in s) c.Favorite = val; RefreshItems(); SaveIfEnabled(); }
        private void ToggleHidden() { var s = Selection(); bool val = s.Any(c => !c.Hidden); foreach (var c in s) c.Hidden = val; pasteQueue.Clear(); RefreshItems(); SaveIfEnabled(); }
        private void DeleteSelected() { var s = Selection(); if (s.Length == 0) return; if (MessageBox.Show("删除所选历史记录？", "轻贴", MessageBoxButtons.YesNo) != DialogResult.Yes) return; foreach (var c in s) history.Items.Remove(c); pasteQueue.Clear(); RefreshItems(); SaveIfEnabled(); }
        private void ClearHistory()
        {
            if (MessageBox.Show("清空内存中和本机保存的所有轻贴历史？不会清空系统剪贴板。", "轻贴", MessageBoxButtons.YesNo) != DialogResult.Yes) return;
            history.Items.Clear(); pasteQueue.Clear(); RefreshItems();
            try { if (File.Exists(storePath)) File.Delete(storePath); SetStatus("轻贴历史已清空。"); }
            catch { SetStatus("内存已清空，但无法删除磁盘历史；请关闭其他实例后重试。"); }
        }
        private bool persistenceGuard;
        private void TogglePersistence()
        {
            if (persistenceGuard) return;
            if (persistence.Checked)
            {
                if (MessageBox.Show("历史将使用当前 Windows 账号的 DPAPI 加密保存至本机；同一账号下的其他程序仍可能读取。是否启用？", "本机保存", MessageBoxButtons.YesNo) != DialogResult.Yes)
                {
                    persistenceGuard = true; persistence.Checked = false; persistenceGuard = false; return;
                }
                try
                {
                    var old = LocalVault.Load(storePath);
                    // Preserve current in-memory metadata on duplicates and chronology.
                    var current = history.Items.ToArray(); history.Items.Clear();
                    foreach (var c in old.Concat(current).OrderBy(x => x.Captured)) history.Add(c);
                    RefreshItems(); SaveIfEnabled();
                }
                catch
                {
                    persistenceGuard = true; persistence.Checked = false; persistenceGuard = false;
                    SetStatus("无法读取已有加密历史，未覆盖旧文件。");
                }
            }
            else
            {
                if (File.Exists(storePath) && MessageBox.Show("已停止保存，是否同时删除此前保存的加密历史？", "本机保存", MessageBoxButtons.YesNo) == DialogResult.Yes)
                {
                    try { File.Delete(storePath); }
                    catch { SetStatus("无法删除旧历史文件。"); return; }
                }
                SetStatus("已停止磁盘保存。");
            }
        }
        private void SaveIfEnabled()
        {
            if (!persistence.Checked) return;
            try { LocalVault.Save(storePath, history.Items); }
            catch { SetStatus("加密历史保存失败，记录仍在内存中。"); }
        }
        protected override void OnFormClosing(FormClosingEventArgs e)
        {
            if (!exiting && e.CloseReason == CloseReason.UserClosing) { e.Cancel = true; Hide(); return; }
            recording = false; captureTimer.Stop(); SaveIfEnabled(); tray.Visible = false; tray.Dispose(); captureTimer.Dispose();
            if (picture.Image != null) picture.Image.Dispose();
            base.OnFormClosing(e);
        }
    }
}
