using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

internal static class SeanergyInk {
    internal static readonly Color Panel = Color.FromArgb(27,42,54);
    internal static readonly Color Ink = Color.FromArgb(244,247,247);
    internal static readonly Color Muted = Color.FromArgb(195,208,215);
    internal static readonly Color Mint = Color.FromArgb(136,227,196);
    internal static readonly Color Gold = Color.FromArgb(230,202,140);
    internal static void Text(Graphics g,string text,Rectangle bounds,int size,Color color,bool bold,bool right=false) {
        if (String.IsNullOrEmpty(text) || bounds.Width < 1) return;
        using (var font=new Font("Malgun Gothic",size,bold?FontStyle.Bold:FontStyle.Regular,GraphicsUnit.Pixel)) {
            TextRenderer.DrawText(g,text,font,bounds,color,TextFormatFlags.NoPadding|TextFormatFlags.NoPrefix|
                TextFormatFlags.EndEllipsis|TextFormatFlags.SingleLine|TextFormatFlags.VerticalCenter|
                (right?TextFormatFlags.Right:TextFormatFlags.Left));
        }
    }
}

// A native Button retains keyboard activation, UI Automation and the original click handlers.
public sealed class SeanergyButton : Button {
    public bool Candidate {get;set;}
    public bool Spell {get;set;}
    public bool Bench {get;set;}
    public bool Current {get;set;}
    public string ChampionName {get;set;}
    public string Rank {get;set;}
    public string Rate {get;set;}
    public string Games {get;set;}
    public Image Illustration {get;set;}
    bool hover;
    public SeanergyButton(){DoubleBuffered=true;}
    protected override void OnMouseEnter(EventArgs e){base.OnMouseEnter(e);hover=true;Invalidate();}
    protected override void OnMouseLeave(EventArgs e){base.OnMouseLeave(e);hover=false;Invalidate();}
    protected override void Dispose(bool disposing){if(disposing && Illustration!=null){Illustration.Dispose();Illustration=null;}base.Dispose(disposing);}
    protected override void OnPaint(PaintEventArgs e){
        var g=e.Graphics;int w=Width,h=Height;
        if(Spell) {
            g.Clear(SeanergyInk.Panel);
            int icon=Math.Min(29,h-20);
            if(Image!=null)g.DrawImage(Image,(w-icon)/2,2,icon,icon);
            TextRenderer.DrawText(g,Text,Font,new Rectangle(1,icon+2,w-2,h-icon-2),
                Enabled?SeanergyInk.Ink:SeanergyInk.Muted,TextFormatFlags.HorizontalCenter|TextFormatFlags.EndEllipsis|TextFormatFlags.NoPadding|TextFormatFlags.SingleLine);
        } else if(!Candidate&&!Bench)base.OnPaint(e);
        else{
            g.Clear(SeanergyInk.Panel);
            g.InterpolationMode=InterpolationMode.HighQualityBicubic;
            if(Candidate){
                int art=h-66;
                var image=Illustration??Image;
                if(image!=null){
                    float zoom=Math.Max(w/(float)image.Width,art/(float)image.Height);
                    int sw=Math.Min(image.Width,(int)Math.Ceiling(w/zoom)),sh=Math.Min(image.Height,(int)Math.Ceiling(art/zoom));
                    var src=new Rectangle((image.Width-sw)/2,(int)((image.Height-sh)*.27),sw,sh);
                    g.DrawImage(image,new Rectangle(0,0,w,art),src,GraphicsUnit.Pixel);
                }
                var fade=new Rectangle(0,art-52,w,52);
                var gradient=Rectangle.Inflate(fade,1,1);
                using(var brush=new LinearGradientBrush(gradient,Color.FromArgb(0,SeanergyInk.Panel),SeanergyInk.Panel,90f)){
                    brush.WrapMode=WrapMode.TileFlipY;
                    g.FillRectangle(brush,fade);
                }
                if(Current){
                    using(var brush=new SolidBrush(SeanergyInk.Panel))g.FillRectangle(brush,10,9,58,23);
                    SeanergyInk.Text(g,"✓ 현재",new Rectangle(15,9,53,23),13,SeanergyInk.Gold,true);
                }
                SeanergyInk.Text(g,ChampionName,new Rectangle(12,art-32,w-24,32),23,SeanergyInk.Ink,true);
                int a=w/4,b=w*45/100;
                if(w>=218){
                    Metric(g,10,art+3,a-12,"순위",Rank,false);
                    Metric(g,a,art+3,b,"경기 수",Games,true);
                    Metric(g,a+b+3,art+3,w-a-b-13,"승률",Rate,true);
                }else{
                    SeanergyInk.Text(g,Rank+" · "+Rate,new Rectangle(9,art+2,w-18,31),16,SeanergyInk.Ink,true);
                    SeanergyInk.Text(g,Games,new Rectangle(9,art+31,w-18,28),13,SeanergyInk.Muted,false);
                }
            }else if(w<132){
                if(Image!=null)g.DrawImage(Image,(w-34)/2,4,34,34);
                SeanergyInk.Text(g,ChampionName,new Rectangle(5,39,w-10,18),13,SeanergyInk.Ink,true);
                SeanergyInk.Text(g,Rank+" · "+Rate,new Rectangle(5,57,w-10,15),11,SeanergyInk.Muted,false);
                SeanergyInk.Text(g,Games,new Rectangle(5,72,w-10,13),10,SeanergyInk.Muted,false);
            }else{
                if(Image!=null)g.DrawImage(Image,7,14,40,40);
                SeanergyInk.Text(g,ChampionName,new Rectangle(54,4,w-57,26),15,SeanergyInk.Ink,true);
                SeanergyInk.Text(g,Rank+" · "+Rate,new Rectangle(54,30,w-57,20),13,SeanergyInk.Muted,false);
                SeanergyInk.Text(g,Games,new Rectangle(54,49,w-57,18),11,SeanergyInk.Muted,false);
            }
        }
        if(!Enabled && (Candidate||Bench) && !Current){
            int x=Bench&&w>=132?7:w-22, y=Bench&&w>=132?13:8;
            using(var background=new SolidBrush(SeanergyInk.Panel)) g.FillRectangle(background,x,y,15,16);
            using(var pen=new Pen(SeanergyInk.Muted)){
                g.DrawArc(pen,x+4,y+2,6,9,180,180);
                g.DrawRectangle(pen,x+3,y+7,8,6);
            }
        }
        if(AccessibleDescription=="선택됨"){
            using(var b=new SolidBrush(SeanergyInk.Panel))g.FillRectangle(b,w-17,1,16,16);
            SeanergyInk.Text(g,"✓",new Rectangle(w-16,0,16,17),13,SeanergyInk.Mint,true);
        }
        if(Enabled&&hover){using(var pen=new Pen(SeanergyInk.Mint,2))g.DrawLine(pen,6,h-6,w-7,h-6);}
        if(Enabled&&Focused){using(var dark=new Pen(Color.Black,3))g.DrawRectangle(dark,2,2,w-5,h-5);g.DrawRectangle(Pens.White,2,2,w-5,h-5);}
    }
    private void Metric(Graphics g,int x,int y,int w,string title,string value,bool right){
        SeanergyInk.Text(g,title,new Rectangle(x,y,w,21),12,SeanergyInk.Muted,false,right);
        SeanergyInk.Text(g,value,new Rectangle(x,y+21,w,31),title=="승률"?19:14,SeanergyInk.Ink,title=="승률",right);
    }
}

public sealed class SeanergyOfferPlate : Control {
    public const int RankRowHeight = 24;
    public string Rarity,Pick,Sample,RankChampion,Rank,RankSample;
    public bool LowRankSample;
    public SeanergyOfferPlate(){DoubleBuffered=true;TabStop=false;AccessibleRole=AccessibleRole.StaticText;}
    protected override void WndProc(ref Message m){if(m.Msg==0x84){m.Result=new IntPtr(-1);return;}base.WndProc(ref m);}
    protected override void OnPaint(PaintEventArgs e){
        var g=e.Graphics;int w=Width,h=Height;g.Clear(Color.FromArgb(18,31,42));
        int rankHeight=String.IsNullOrEmpty(RankChampion)?0:RankRowHeight;
        int header=(h-rankHeight)/2,cut=w/2;
        string name=String.IsNullOrEmpty(Text)?"인식 못 함":Text;
        int left=12;
        if(name=="인식 못 함"){using(var pen=new Pen(SeanergyInk.Muted)){pen.DashStyle=DashStyle.Dash;g.DrawRectangle(pen,9,header/2-5,10,10);} left=25;}
        if(w<196){
            SeanergyInk.Text(g,name,new Rectangle(left,1,w-left-4,26),14,SeanergyInk.Ink,true);
            SeanergyInk.Text(g,Rarity,new Rectangle(left,26,w-left-4,20),11,SeanergyInk.Gold,false);
        }else{
            int rarity=String.IsNullOrEmpty(Rarity)?0:Math.Min(66,w/3);
            SeanergyInk.Text(g,name,new Rectangle(left,1,w-left-rarity-5,header-1),w<240?15:20,SeanergyInk.Ink,true);
            SeanergyInk.Text(g,Rarity,new Rectangle(w-rarity-5,1,rarity,header-1),12,SeanergyInk.Gold,true,true);
        }
        using(var pen=new Pen(Color.FromArgb(54,73,85)))g.DrawLine(pen,9,header,w-9,header);
        if (!String.IsNullOrEmpty(Rank)) {
            bool hasRankSample = !String.IsNullOrEmpty(RankSample);
            bool compactSample = w < 240;
            int sampleWidth = hasRankSample ? (compactSample ? 86 : 114) : 0;
            string rankText = hasRankSample ? Rank + (compactSample ? " " : " · ") + RankChampion : RankChampion + " · " + Rank;
            SeanergyInk.Text(g, rankText, new Rectangle(9,header,w-sampleWidth-18,rankHeight),
                compactSample ? 13 : 14, SeanergyInk.Ink, true);
            if (hasRankSample) {
                string warning = LowRankSample ? "⚠ " : "";
                string sampleText = (compactSample ? "" : "표본 ") + warning + RankSample + "경기";
                SeanergyInk.Text(g, sampleText, new Rectangle(w-sampleWidth-9,header,sampleWidth,rankHeight), 12,
                    LowRankSample ? SeanergyInk.Gold : SeanergyInk.Muted, false, true);
            }
        }
        int statsTop=header+rankHeight;
        if(w<276){
            int half=(h-statsTop)/2;
            SeanergyInk.Text(g,"전체 픽률 "+Pick,new Rectangle(8,statsTop,w-16,half),13,SeanergyInk.Ink,true);
            SeanergyInk.Text(g,"전체 표본 "+Sample,new Rectangle(8,statsTop+half,w-16,half),12,SeanergyInk.Muted,false);
        }else{
            SeanergyInk.Text(g,"전체 픽률",new Rectangle(10,statsTop,62,h-statsTop),13,SeanergyInk.Muted,false);
            SeanergyInk.Text(g,Pick,new Rectangle(71,statsTop,cut-77,h-statsTop),16,SeanergyInk.Ink,true,true);
            SeanergyInk.Text(g,"전체 표본 "+Sample,new Rectangle(cut+5,statsTop,w-cut-15,h-statsTop),12,SeanergyInk.Ink,false,true);
        }
    }
}
