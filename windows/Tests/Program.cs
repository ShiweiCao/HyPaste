using System;
using System.Linq;
using HyPasteWindows;

internal static class Test
{
    private static int checks;
    private static void Assert(bool result, string name)
    {
        if (!result) throw new Exception("FAIL: " + name);
        checks++;
        Console.WriteLine("PASS: " + name);
    }
    private static void Main()
    {
        var h = new History();
        h.Add(new Clip { Kind="Text", Text="测试中文", Source="Editor", Favorite=true, Note="CRM", Hidden=true });
        string original = h.Items[0].Id;
        h.Add(new Clip { Kind="Text", Text="测试中文", Source="Browser" });
        Assert(h.Items.Count==1, "identical content deduplication");
        Assert(h.Items[0].Id==original && h.Items[0].Favorite && h.Items[0].Hidden && h.Items[0].Note=="CRM", "retain metadata");
        Assert(!h.Search("中文","All","",false,false).Any(), "hidden by default");
        Assert(h.Search("crm","Text","BROWSER",true,true).Single().Id==original, "keyword/source/favorite filters");
        h.Add(new Clip { Kind="Link", Text="https://example.com", Source="Browser" });
        Assert(h.Search("","Link","",false,false).Count()==1, "type filter");
        var a = new Clip { Kind="Files", Files=new[]{"a","bc"} };
        var b = new Clip { Kind="Files", Files=new[]{"ab","c"} };
        Assert(a.Fingerprint()!=b.Fingerprint(), "unambiguous file list fingerprint");
        h.Add(a); h.Add(b);
        h.Add(new Clip { Kind="Image", Picture=new byte[]{1,2,3} });
        var copy = History.Deserialize(History.Serialize(h.Items));
        Assert(copy.Count==h.Items.Count, "serialization count");
        Assert(copy.Single(x=>x.Kind=="Image").Picture.SequenceEqual(new byte[]{1,2,3}), "image payload roundtrip");
        Assert(copy.Single(x=>x.Id==original).Hidden && copy.Single(x=>x.Id==original).Text=="测试中文", "Unicode and flags roundtrip");
        for(int i=0;i<History.MaxCount+5;i++) h.Add(new Clip { Kind="Text", Text="entry"+i });
        Assert(h.Items.Count==History.MaxCount, "bounded history count");
        Assert(h.Items.Any(x=>x.Id==original), "favorite retained during ordinary eviction");
        var byteBound=new History();
        for(int i=0;i<4;i++) { var data=new byte[12*1024*1024]; data[0]=(byte)i; byteBound.Add(new Clip{Kind="Image",Picture=data}); }
        Assert(byteBound.Items.Sum(x=>(long)x.Bytes)<=History.MaxBytes, "bounded payload volume");
        byteBound.Add(new Clip{Kind="Image",Picture=new byte[History.MaxBytes+1]});
        Assert(byteBound.Items.All(x=>x.Bytes<=History.MaxBytes), "oversized payload rejected");
        Console.WriteLine(checks+" checks passed.");
    }
}
