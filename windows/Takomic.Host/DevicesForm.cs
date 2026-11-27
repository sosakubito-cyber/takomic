namespace Takomic.Host;

/// <summary>Lists paired phones and lets the user unpair them.</summary>
internal sealed class DevicesForm : Form
{
    private readonly PairingStore _store;
    private readonly ListView _list = new()
    {
        Dock = DockStyle.Fill, View = View.Details, FullRowSelect = true, MultiSelect = false,
    };

    public DevicesForm(PairingStore store)
    {
        _store = store;
        Text = L.T("Takomic — つないだスマホ");
        Icon = TrayApp.AppIcon;
        ClientSize = new Size(560, 320);
        StartPosition = FormStartPosition.CenterScreen;
        Font = new Font("Yu Gothic UI", 10f);
        _list.Columns.Add(L.T("名前"), 200);
        _list.Columns.Add(L.T("つないだ日"), 160);
        _list.Columns.Add(L.T("最後に使った日時"), 180);
        var remove = new Button { Text = L.T("選んだスマホの登録を解除"), Dock = DockStyle.Bottom, Height = 40 };
        remove.Click += (_, _) => RemoveSelected();
        Controls.Add(_list);
        Controls.Add(remove);
        _store.Changed += Reload;
        FormClosed += (_, _) => _store.Changed -= Reload;
        Reload();
    }

    private void Reload()
    {
        if (InvokeRequired) { BeginInvoke(Reload); return; }
        _list.Items.Clear();
        foreach (var d in _store.Devices.OrderByDescending(d => d.PairedAt))
        {
            var item = new ListViewItem(new[]
            {
                d.Name, d.PairedAt.ToString("yyyy/MM/dd HH:mm"), d.LastSeen?.ToString("yyyy/MM/dd HH:mm") ?? "—",
            }) { Tag = d.DeviceId };
            _list.Items.Add(item);
        }
    }

    private void RemoveSelected()
    {
        if (_list.SelectedItems.Count == 0) return;
        var item = _list.SelectedItems[0];
        var ok = MessageBox.Show(this,
            L.F("「{0}」の登録を解除しますか？\nこのスマホからは、もう一度 QR コードを読むまで接続できなくなります。", item.Text),
            "Takomic", MessageBoxButtons.OKCancel, MessageBoxIcon.Question);
        if (ok == DialogResult.OK)
        {
            _store.Remove((string)item.Tag!);
        }
    }
}
