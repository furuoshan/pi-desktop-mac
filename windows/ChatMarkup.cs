using System.Text.RegularExpressions;

namespace PiDesktopWin;
internal enum PartKind { Text, Literal, Strong, InlineMath, DisplayMath, LocalImage }
internal record struct Piece(PartKind Kind,string Raw,string Value);
internal static class ChatMarkup {
    // Match literal regions before math, and math before emphasis. Leave incomplete markers alone.
    private static readonly Regex Tokens=new(@"(?ms)^ {0,3}(?<f>`{3,}|~{3,})[^\n]*\n.*?(?:^ {0,3}\k<f>[ \t]*(?=\r?$)|\z)|(?<code>`+)[^\n]*?\k<code>|(?<!\\)\$\$(?<block>.+?)(?<!\\)\$\$|(?<!\\)\\\[(?<block>.+?)\\\]|(?<!\\)\\\((?<inline>.+?)\\\)|(?<![\\$])\$(?![\s$])(?<inline>[^\n$]+?)(?<![\s\\])\$(?![\d$])|!\[[^\]\n]*\]\((?:<(?<img>[^>\n]+)>|(?<img>[^\s)]+))\)",RegexOptions.CultureInvariant,TimeSpan.FromMilliseconds(120));
    private static readonly Regex Stars=new(@"(?<![\\*])\*\*(?![\s*])(?<bold>[^\n]+?)(?<![\s\\*])\*\*(?!\*)",RegexOptions.CultureInvariant,TimeSpan.FromMilliseconds(60));
    public static List<Piece> Parse(string text){
        var result=new List<Piece>();
        void Plain(string value){int off=0;if(value.Contains("**")){foreach(Match m in Stars.Matches(value)){if(m.Index>off)result.Add(new(PartKind.Text,value[off..m.Index],value[off..m.Index]));result.Add(new(PartKind.Strong,m.Value,m.Groups["bold"].Value));off=m.Index+m.Length;}}if(off<value.Length)result.Add(new(PartKind.Text,value[off..],value[off..]));}
        try{int pos=0;foreach(Match m in Tokens.Matches(text)){Plain(text[pos..m.Index]);var kind=PartKind.Literal;var val=m.Value;foreach(var (key,k) in new[]{("block",PartKind.DisplayMath),("inline",PartKind.InlineMath),("img",PartKind.LocalImage)})if(m.Groups[key].Success){kind=k;val=m.Groups[key].Value;break;}result.Add(new(kind,m.Value,val));pos=m.Index+m.Length;}Plain(text[pos..]);return result;}
        catch(RegexMatchTimeoutException){return new(){new(PartKind.Text,text,text)};}
    }
    public static string UserText(string s){if(!s.StartsWith("<skill name=\"",StringComparison.Ordinal))return s;var end=s.IndexOf("\" location=\"",13,StringComparison.Ordinal);return end>13 && s.Contains("\n</skill>")?"/skill:"+s[13..end]:s;}
}
