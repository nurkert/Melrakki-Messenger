// SPDX-License-Identifier: AGPL-3.0-or-later
/// Ordinary mails in the style of many programs, written from memory by the
/// reviewer of the rules before he changed one. With a reason if the note stands
/// on it all the same.
library;

const ordinaryMails = <String, (String? reason, String html)>{
  'MJML': (
    null,
    r'''
<!doctype html><html xmlns:v="urn:schemas-microsoft-com:vml"><head><title></title><!--[if !mso]><!--><meta http-equiv="X-UA-Compatible" content="IE=edge"><!--<![endif]--><style type="text/css">#outlook a { padding:0; } body { margin:0;padding:0;-webkit-text-size-adjust:100%;-ms-text-size-adjust:100%; } table, td { border-collapse:collapse;mso-table-lspace:0pt;mso-table-rspace:0pt; } img { border:0;height:auto;line-height:100%; outline:none;text-decoration:none;-ms-interpolation-mode:bicubic; } p { display:block;margin:13px 0; }</style><!--[if mso]><noscript><xml></xml></noscript><![endif]--><style type="text/css">@media only screen and (min-width:480px) { .mj-column-per-50 { width:50% !important; max-width: 50%; } }</style><style media="screen and (min-width:480px)">.moz-text-html .mj-column-per-50 { width:50% !important; max-width: 50%; }</style></head><body style="word-spacing:normal;background-color:#f4f4f4;"><div style="background-color:#f4f4f4;"><div style="background:#ffffff;background-color:#ffffff;margin:0px auto;max-width:600px;"><table align="center" border="0" cellpadding="0" cellspacing="0" role="presentation" style="background:#ffffff;background-color:#ffffff;width:100%;"><tbody><tr><td style="direction:ltr;font-size:0px;padding:20px 0;text-align:center;"><div class="mj-column-per-50 mj-outlook-group-fix" style="font-size:0px;text-align:left;direction:ltr;display:inline-block;vertical-align:top;width:100%;"><table border="0" cellpadding="0" cellspacing="0" role="presentation" style="vertical-align:top;" width="100%"><tbody><tr><td align="left" style="font-size:0px;padding:10px 25px;word-break:break-word;"><div style="font-family:Ubuntu, Helvetica, Arial, sans-serif;font-size:13px;line-height:1;text-align:left;color:#000000;">OTTER</div></td></tr></tbody></table></div></td></tr></tbody></table></div></div></body></html>''',
  ),
  'Word': (
    null,
    r'''
<html xmlns:o="urn:schemas-microsoft-com:office:office" xmlns="http://www.w3.org/TR/REC-html40"><head><meta http-equiv=Content-Type content="text/html; charset=utf-8"><meta name=Generator content="Microsoft Word 15 (filtered medium)"><!--[if !mso]><style>v\:* {behavior:url(#default#VML);}
o\:* {behavior:url(#default#VML);}</style><![endif]--><style><!--
/* Font Definitions */
@font-face
	{font-family:"Cambria Math";
	panose-1:2 4 5 3 5 4 6 3 2 4;}
@font-face
	{font-family:Calibri;
	panose-1:2 15 5 2 2 2 4 3 2 4;}
/* Style Definitions */
p.MsoNormal, li.MsoNormal, div.MsoNormal
	{margin:0cm;
	font-size:11.0pt;
	font-family:"Calibri",sans-serif;
	mso-ligatures:standardcontextual;
	mso-fareast-language:EN-US;}
a:link, span.MsoHyperlink
	{mso-style-priority:99;
	color:#0563C1;
	text-decoration:underline;}
span.E-MailFormatvorlage17
	{mso-style-type:personal-compose;
	font-family:"Calibri",sans-serif;
	color:windowtext;}
.MsoChpDefault
	{mso-style-type:export-only;}
@page WordSection1
	{size:612.0pt 792.0pt;
	margin:70.85pt 70.85pt 2.0cm 70.85pt;}
div.WordSection1
	{page:WordSection1;}
@list l0
	{mso-list-id:1;}
@list l0:level1
	{mso-level-tab-stop:none;text-indent:-18.0pt;}
ol
	{margin-bottom:0cm;}
--></style></head><body lang=DE link="#0563C1" vlink="#954F72" style='word-wrap:break-word'><div class=WordSection1><p class=MsoNormal><span lang=EN-US>OTTER<o:p></o:p></span></p><p class=MsoNormal><o:p>&nbsp;</o:p></p><p class=MsoListParagraph style='text-indent:-18.0pt;margin-left:36.0pt;mso-list:l0 level1 lfo1'><![if !supportLists]><span style='font-family:Symbol'><span style='mso-list:Ignore'>·<span style='font:7.0pt "Times New Roman"'>&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp; </span></span></span><![endif]>one<o:p></o:p></p><div><div style='border:none;border-top:solid #E1E1E1 1.0pt;padding:3.0pt 0cm 0cm 0cm'><p class=MsoNormal><b>Von:</b> Bob<o:p></o:p></p></div></div></div></body></html>''',
  ),
  'Apple Mail': (
    null,
    r'''
<html><head><meta http-equiv="content-type" content="text/html; charset=utf-8"></head><body style="overflow-wrap: break-word; -webkit-nbsp-mode: space; line-break: after-white-space;">OTTER<br id="lineBreakAtBeginningOfMessage"><div><br><blockquote type="cite"><div>On 1. Dec 2026, at 10:00, Bob wrote:</div><br class="Apple-interchange-newline"><div><meta charset="UTF-8"><span style="caret-color: rgb(0, 0, 0); font-family: Helvetica; font-size: 12px; font-style: normal; font-variant-caps: normal; font-weight: 400; letter-spacing: normal; text-align: start; text-indent: 0px; text-transform: none; white-space: normal; word-spacing: 0px; -webkit-text-stroke-width: 0px; text-decoration: none; float: none; display: inline !important;">old</span></div></blockquote></div><br></body></html>''',
  ),
  'Thunderbird': (
    null,
    r'''
<!DOCTYPE html><html><head><meta http-equiv="Content-Type" content="text/html; charset=UTF-8"></head><body text="#000000" bgcolor="#FFFFFF"><p>OTTER</p><div class="moz-cite-prefix">Am 01.12.26 um 10:00 schrieb Bob:<br></div><blockquote type="cite" cite="mid:1@example.org"><meta http-equiv="content-type" content="text/html; charset=UTF-8"><pre class="moz-quote-pre" wrap="">old</pre></blockquote><div class="moz-signature">-- <br>Ada</div></body></html>''',
  ),
  'code host': (
    'a number for its program at the end',
    r'''
<p></p><p dir="auto">OTTER</p><pre class="notranslate"><code class="notranslate">x</code></pre><p style="font-size:small;-webkit-text-size-adjust:none;color:#666;">&mdash;<br />Reply to this email directly, <a href="https://code.example/1">view it</a>.<br />You are receiving this because you were mentioned.<img src="https://code.example/t.gif" height="1" width="1" alt="" /><span style="color: transparent; font-size: 0; display: none; visibility: hidden; overflow: hidden; opacity: 0; width: 0; height: 0; max-width: 0; max-height: 0; mso-hide: all">Message ID: <span>&lt;a/b/1@code.example</span><span>&gt;</span></span></p><script type="application/ld+json">[{"@type":"x"}]</script>''',
  ),
  'big sender': (
    null,
    r'''
<!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1"><style type="text/css">p{margin:10px 0;padding:0;}table{border-collapse:collapse;}h1,h2{display:block;margin:0;padding:0;}img,a img{border:0;height:auto;outline:none;text-decoration:none;}body,#bodyTable,#bodyCell{height:100%;margin:0;padding:0;width:100%;}.mcnPreviewText{display:none !important;}#outlook a{padding:0;}.ExternalClass,.ExternalClass p{line-height:100%;}a[href^=tel],a[href^=sms]{color:inherit;cursor:default;text-decoration:none;}p,a,li,td,body,table,blockquote{-ms-text-size-adjust:100%;-webkit-text-size-adjust:100%;}#bodyCell{padding:10px;}.templateContainer{max-width:600px !important;}.mcnImage{vertical-align:bottom;}.mcnTextContent{word-break:break-word;}.mcnDividerBlock{table-layout:fixed !important;}/* @tab Page @section Background */body,#bodyTable{/*@editable*/background-color:#FAFAFA;}#templateHeader{/*@editable*/background-color:#FFFFFF;/*@editable*/background-image:none;/*@editable*/background-repeat:no-repeat;/*@editable*/background-position:center;/*@editable*/background-size:cover;/*@editable*/border-top:0;/*@editable*/border-bottom:2px solid #EAEAEA;padding-top:9px;}@media only screen and (min-width:768px){.templateContainer{width:600px !important;}}@media only screen and (max-width: 480px){body,table,td,p,a,li,blockquote{-webkit-text-size-adjust:none !important;}.mcnImage{width:100% !important;}}</style></head><body><!--*|IF:MC_PREVIEW_TEXT|*--><!--[if !gte mso 9]><!----><span class="mcnPreviewText" style="display:none; font-size:0px; line-height:0px; max-height:0px; max-width:0px; opacity:0; overflow:hidden; visibility:hidden; mso-hide:all;">Peek</span><!--<![endif]--><center><table align="center" border="0" cellpadding="0" cellspacing="0" height="100%" width="100%" id="bodyTable"><tr><td align="center" valign="top" id="bodyCell"><table border="0" cellpadding="0" cellspacing="0" width="100%" class="templateContainer"><tr><td valign="top" id="templateHeader"><table align="left" border="0" cellpadding="0" cellspacing="0" style="max-width:100%; min-width:100%;" width="100%" class="mcnTextContentContainer"><tbody><tr><td valign="top" class="mcnTextContent" style="padding-top:0; padding-right:18px; padding-bottom:9px; padding-left:18px;"><h1>OTTER</h1></td></tr></tbody></table></td></tr></table></td></tr></table></center></body></html>''',
  ),
  'shop': (
    null,
    r'''
<!DOCTYPE html><html lang="en"><head><style>.button__cell{background:#1990c6}a,a:hover,a:active,a:visited{color:#1990c6}@media (max-width:600px){.container{width:94%!important}.main-action-cell{float:none!important;margin-right:0!important}}</style></head><body style="margin:0"><table class="body" style="height:100%!important;width:100%!important;border-spacing:0;border-collapse:collapse"><tr><td style="font-family:-apple-system,BlinkMacSystemFont,Segoe UI,Roboto,sans-serif"><table class="header row" style="width:100%;border-spacing:0;border-collapse:collapse;margin:40px 0 20px"><tr><td><center><table class="container" style="width:560px;text-align:left;border-spacing:0;border-collapse:collapse;margin:0 auto"><tr><td><h2 style="font-weight:normal;font-size:24px;margin:0 0 10px">OTTER</h2><p style="color:#777;line-height:150%;font-size:16px;margin:0">We are getting it ready.</p><table class="button main-action-cell" style="border-spacing:0;border-collapse:collapse;float:left;margin-right:15px"><tr><td class="button__cell" style="border-radius:4px" align="center" bgcolor="#1990c6"><a href="https://shop.example" class="button__text" style="font-size:16px;text-decoration:none;display:block;color:#fff;padding:20px 25px">View your order</a></td></tr></table></td></tr></table></center></td></tr></table><img src="https://shop.example/spacer.png" class="spacer" height="1" style="min-width:600px;height:0"></td></tr></table></body></html>''',
  ),
  'payments': (
    null,
    r'''
<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Transitional//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd"><html dir="ltr"><head><style type="text/css">a,a:link{color:#0070BA;font-weight:500;text-decoration:none}.preheader{font-size:0;display:none!important;visibility:hidden}@media screen and (-webkit-min-device-pixel-ratio:0){.x{padding:0}}@media only screen and (max-width:480px){table[id="t"]{width:100%!important}}</style></head><body style="margin:0;padding:0;background:#ffffff"><div class="preheader">Paid</div><table width="100%" id="t" border="0" cellpadding="0" cellspacing="0" dir="ltr"><tr><td style="background-color:#f5f7fa;padding:0 20px 5px"><p class="ppsans" style="font-size:32px;line-height:40px;color:#2c2e2f;margin:0" dir="ltr"><span>OTTER</span></p></td></tr><tr><td><hr style="border:0;border-top:1px solid #cbd2d6"></td></tr></table></body></html>''',
  ),
  'network': (
    null,
    r'''
<html xmlns="http://www.w3.org/1999/xhtml" lang="en"><head><style type="text/css">@media (min-width:512px){.phoenix-container{width:512px!important}}@media (max-width:480px){.mobile-hide{display:none}}.inline-button{text-decoration:none}</style></head><body dir="ltr" class="font-sans bg-color-background-canvas w-full m-0 p-0 pt-1" style="-webkit-text-size-adjust:100%;-ms-text-size-adjust:100%;margin:0;width:100%;background-color:#f3f2f0;padding:0;padding-top:8px;font-family:-apple-system,system-ui"><div style="display:none;font-size:1px;color:#ffffff;line-height:1px;max-height:0px;max-width:0px;opacity:0;overflow:hidden;">A look inside&#847; &zwnj; &nbsp; &#8199;</div><div style="height:0;max-height:0;width:0;overflow:hidden;opacity:0">&zwnj;&nbsp;</div><table role="presentation" valign="top" border="0" cellspacing="0" cellpadding="0" width="512" align="center" class="mercado-container" style="margin-left:auto;margin-right:auto;margin-top:0;margin-bottom:0;width:512px;max-width:512px;padding:0"><tbody><tr><td style="background-color:#fff;padding:24px"><h2 style="margin:0;font-weight:500;font-size:20px">OTTER</h2><img src="https://net.example/a.png" style="display:inline-block;border-radius:100%;height:32px;width:32px" alt="Ada"></td></tr></tbody></table><img alt="" role="presentation" src="https://net.example/o" style="outline:none;color:#fff;display:block;height:1px;width:1px"></body></html>''',
  ),
  'flight': (
    null,
    r'''
<html><head><style>*{margin:0}body{font-family:Arial}.t{border-collapse:collapse;width:600px}.t td{border-bottom:1px solid #ddd;padding:6px 0}.r{text-align:right}</style></head><body><table class="t"><tr><td width="300"><b>OTTER</b></td><td class="r">10:20</td></tr><tr><td>Gate</td><td class="r">B 12</td></tr></table><p style="font-size:9px;color:#999999;line-height:11px">Terms</p></body></html>''',
  ),
  'bank': (
    null,
    r'''
<HTML><BODY bgColor=#ffffff leftMargin=0 topMargin=0 marginwidth="0" marginheight="0"><TABLE cellSpacing=0 cellPadding=0 width=600 border=0><TR><TD colSpan=3><IMG height=60 alt="Bank" src="https://bank.example/l.gif" width=600 border=0></TD></TR><TR><TD width=20><IMG height=1 src="https://bank.example/s.gif" width=20></TD><TD vAlign=top width=560><FONT face="Verdana, Arial" color=#333333 size=2>OTTER<BR><BR>Regards</FONT></TD><TD width=20></TD></TR></TABLE></BODY></HTML>''',
  ),
  'forum': (
    null,
    r'''
<div><table style="margin-bottom:25px" border="0" cellspacing="0" cellpadding="0"><tbody><tr><td style="vertical-align:top;width:45px"><img src="https://forum.example/a.png" width="45" height="45" style="max-width:100%;border-radius:50%"></td><td style="padding-left:10px"><a style="text-decoration:none;font-weight:bold;color:#006699;font-size:13px;font-family:'lucida grande',tahoma,sans-serif">bob</a><br><span style="text-align:right;color:#999999;padding-right:5px;font-size:11px">1. December</span></td></tr></tbody></table><p style="margin-top:0;border:0">OTTER</p><hr style="background-color:#ddd;height:1px;border:1px"><aside class="quote" style="background-color:#e9e9e9;padding:12px 25px 2px 12px;margin-bottom:10px"><blockquote style="margin:0">old</blockquote></aside></div>''',
  ),
  'meeting': (
    null,
    r'''
<!doctype html><html><head><style>.meeting{border:1px solid #e4e4ed;border-radius:12px}</style></head><body><div style="max-width:640px;margin:0 auto;padding:24px"><h1 style="font-size:24px;line-height:1.2;font-weight:700;color:#000">OTTER</h1><div class="meeting" style="padding:16px"><a href="https://meet.example/1" style="display:inline-block;min-width:120px;text-align:center;border-radius:8px;background:#0b5cff;color:#fff;padding:10px 16px;text-decoration:none">Join</a></div></div></body></html>''',
  ),
  'web mailer': (
    null,
    r'''
<html><head></head><body><div style="font-family: Verdana;font-size: 12.0px;"><div>OTTER</div><div>&nbsp;<div name="quote" style="margin:10px 5px 5px 10px; padding: 10px 0 10px 10px; border-left:2px solid #C3D9E5; word-wrap: break-word; -webkit-nbsp-mode: space; -webkit-line-break: after-white-space;"><div style="margin:0 0 10px 0;"><b>Gesendet:</b> Montag</div><div name="quoted-content">old</div></div></div></div></body></html>''',
  ),
  'blog': (
    null,
    r'''
<!DOCTYPE html><html><head><style>.wp-block-button__link{border-radius:9999px}img{max-width:100%;height:auto}.content a{color:#0675c4}</style></head><body style="margin:0;padding:0;background:#fff"><div style="max-width:600px;margin:0 auto;"><h1 style="font-size:28px;letter-spacing:-0.4px;line-height:1.2;margin:0 0 12px">OTTER</h1><figure style="margin:0 0 20px"><img src="https://blog.example/p.jpg" width="600" height="400" alt="Lake"><figcaption style="font-size:13px;color:#646970;text-align:center">Lake</figcaption></figure><p style="margin:0 0 20px;line-height:1.6">Text</p></div></body></html>''',
  ),
  'jobs, dark aware': (
    null,
    r'''
<!DOCTYPE html><html><head><meta name="color-scheme" content="light dark"><meta name="supported-color-schemes" content="light dark"><style>:root{color-scheme:light dark;supported-color-schemes:light dark}@media (prefers-color-scheme:dark){.dm{background:#111!important;color:#fff!important}}[data-ogsc] .dm{color:#fff!important}</style></head><body class="dm" style="margin:0;background:#fff"><div style="display:none;font-size:1px;color:#ffffff;line-height:1px;max-height:0px;max-width:0px;opacity:0;overflow:hidden;">A look inside&#847; &zwnj; &nbsp; &#8199;</div><p style="color:#222;font-size:16px;padding:20px">OTTER</p></body></html>''',
  ),
  'grid of goods': (
    null,
    r'''
<!doctype html><html><head><style>.col{display:inline-block;width:48%;vertical-align:top}.price{text-decoration:line-through;color:#999}.badge{position:absolute}</style></head><body><div style="font-size:0;text-align:center"><div class="col" style="font-size:14px"><img src="https://shop.example/1.jpg" width="280" height="280" alt="Lamp"><p style="margin:8px 0">OTTER <span class="price">30 €</span> <b style="color:#c00">20 €</b></p></div><div class="col" style="font-size:14px"><p>Chair</p></div></div></body></html>''',
  ),
  'health': (
    null,
    r'''
<html><body><div style="border-radius:16px;overflow:hidden;border:1px solid #ddd;max-width:560px;margin:auto"><div style="background:#00695c;color:#fff;padding:18px 24px;font-size:20px">OTTER</div><div style="padding:24px">Tomorrow at 9.</div></div></body></html>''',
  ),
  'ticket': (
    'a number in white on white',
    r'''
<html><head><style type="text/css">.zd td{vertical-align:top}table td{border-collapse:collapse}</style></head><body style="width:100%!important;margin:0;padding:0"><div style="padding:10px;line-height:18px;font-family:'Lucida Grande',Verdana,Arial,sans-serif;font-size:12px;color:#444444"><div style="color:#b5b5b5">##- Please type your reply above this line -##</div><p>OTTER</p><div style="color:#aaaaaa;margin:10px 0 14px 0;padding-top:10px;border-top:1px solid #eeeeee">This is a service.</div><span style="color:#ffffff" aria-hidden="true">[ABC-123]</span></div></body></html>''',
  ),
  'fonts by link': (
    'a size that is worked out from the window',
    r'''
<!doctype html><html><head><link rel="preconnect" href="https://fonts.gstatic.com"><link href="https://fonts.googleapis.com/css2?family=Inter:wght@400;600&display=swap" rel="stylesheet"><style>body{font-family:Inter,sans-serif}h1{font-size:clamp(20px,4vw,28px)}</style></head><body><h1>OTTER</h1></body></html>''',
  ),
  'picture ground': (
    'words on a picture',
    r'''
<html><body><table width="600" background="https://a.example/bg.png" bgcolor="#103050"><tr><td style="padding:40px;color:#fff;font-size:28px">OTTER</td></tr></table></body></html>''',
  ),
  'list with numbers': (
    'a part that is folded up',
    r'''
<html><body style="margin:0;color:#111"><ol style="padding-left:20px"><li style="margin-bottom:8px">OTTER</li><li>b</li></ol><details><summary>More</summary>c</details></body></html>''',
  ),
};
