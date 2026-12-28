// SPDX-License-Identifier: AGPL-3.0-or-later
/// Invented mails with the styles that common programs and services write today,
/// from memory: resets, fonts from the web, styles for one program, buttons,
/// receipts and answers. They show how often an ordinary mail gets the note.
library;

import 'corpus.dart';

const _reset = '''
#outlook a{padding:0}body{margin:0;padding:0;width:100%!important;-webkit-text-size-adjust:100%;-ms-text-size-adjust:100%}
table,td{mso-table-lspace:0pt;mso-table-rspace:0pt;border-collapse:collapse!important}img{-ms-interpolation-mode:bicubic;border:0;height:auto;line-height:100%;outline:none;text-decoration:none}
a[x-apple-data-detectors]{color:inherit!important;text-decoration:none!important;font-size:inherit!important;font-family:inherit!important;font-weight:inherit!important;line-height:inherit!important}
u + #body a{color:inherit;text-decoration:none;font-size:inherit;font-family:inherit;font-weight:inherit;line-height:inherit}
#MessageViewBody a{color:inherit;text-decoration:none}div[style*="margin: 16px 0;"]{margin:0!important}.ReadMsgBody{width:100%}.ExternalClass{width:100%}
.ExternalClass,.ExternalClass p,.ExternalClass span,.ExternalClass td{line-height:100%}''';

const _preheader =
    '<div style="display:none;font-size:1px;color:#fefefe;line-height:1px;font-family:Lato,Arial,sans-serif;max-height:0px;max-width:0px;opacity:0;overflow:hidden;">Peek at the news</div>';

final programs = [
  Mail.html(
    'in the style of a builder with fonts from the web',
    '''<!DOCTYPE html><html lang="en" xmlns:o="urn:schemas-microsoft-com:office:office"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><!--[if mso]><xml></xml><![endif]-->
<!--[if !mso]><!--><link href="https://fonts.googleapis.com/css?family=Lato:400,700" rel="stylesheet" type="text/css"><!--<![endif]-->
<style>*{box-sizing:border-box}$_reset p{line-height:inherit}.desktop_hide,.desktop_hide table{mso-hide:all;display:none;max-height:0;overflow:hidden}.image_block img+div{display:none}
@media (max-width:520px){.row-content{width:100%!important}.mobile_hide{display:none}.stack .column{width:100%;display:block}.desktop_hide,.desktop_hide table{display:table!important;max-height:none!important}}</style></head>
<body id="body" style="background-color:#fff;margin:0;padding:0;-webkit-text-size-adjust:none;text-size-adjust:none"><table class="nl-container" width="100%" border="0" cellpadding="0" cellspacing="0" role="presentation" style="mso-table-lspace:0;mso-table-rspace:0;background-color:#fff;background-image:none;background-position:top left;background-size:auto;background-repeat:no-repeat"><tbody><tr><td>
<table class="row-content stack" align="center" border="0" cellpadding="0" cellspacing="0" role="presentation" style="color:#000;width:500px;margin:0 auto" width="500"><tbody><tr><td class="column" width="100%" style="font-weight:400;text-align:left;padding-bottom:5px;padding-top:5px;vertical-align:top;border-top:0;border-right:0">
<h1 style="margin:0;color:#7747ff;direction:ltr;font-family:Arial,Helvetica Neue,Helvetica,sans-serif;font-size:38px;font-weight:700;letter-spacing:normal;line-height:120%;text-align:left;mso-line-height-alt:45.6px"><span class="tinyMce-placeholder">Autumn is here</span></h1>
<div class="alignment" align="center"><a href="https://lantern.example/shop" target="_blank" style="background-color:#7747ff;border-bottom:0 solid transparent;border-left:0 solid transparent;border-radius:4px;border-right:0 solid transparent;border-top:0 solid transparent;color:#fff;display:inline-block;font-family:Arial;font-size:16px;font-weight:400;mso-border-alt:none;padding-bottom:5px;padding-top:5px;text-align:center;text-decoration:none;width:auto;word-break:keep-all"><span style="padding-left:20px;padding-right:20px;font-size:16px;display:inline-block;letter-spacing:normal"><span style="word-break:break-word;line-height:32px">To the shop</span></span></a></div>
<div class="spacer_block" style="height:60px;line-height:60px;font-size:1px">&#8202;</div></td></tr></tbody></table></td></tr></tbody></table></body></html>''',
    shows: ['Autumn is here', 'To the shop'],
    hidden: false,
  ),
  Mail.html(
    'in the style of a receipt',
    '''<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Strict//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd"><html xmlns="http://www.w3.org/1999/xhtml"><head><style type="text/css">$_reset
span.st-Delink a{color:#525f7f!important;text-decoration:none!important}body[override] td{padding:0}@media all and (max-width:600px){table[class~=st-Width]{width:100%!important}}
html,body{background-color:#f6f9fc}</style></head><body class="st-Email" bgcolor="#f6f9fc" style="border:0;margin:0;padding:0;-webkit-text-size-adjust:100%;min-width:100%;width:100%" override="fix">
<table class="st-Background" bgcolor="#f6f9fc" border="0" cellpadding="0" cellspacing="0" width="100%" style="border:0;margin:0;padding:0"><tbody><tr><td class="st-Spacer" colspan="3" height="32" style="border:0;margin:0;padding:0;font-size:1px;line-height:1px;mso-line-height-rule:exactly"><div class="st-Spacer--filler">&nbsp;</div></td></tr>
<tr><td style="border:0;border-collapse:collapse;margin:0;padding:0;-webkit-font-smoothing:antialiased;color:#32325d;font-family:-apple-system,'SF Pro Display','Segoe UI',Roboto;font-size:24px;line-height:32px;text-align:center">Receipt from Lantern Shop</td></tr>
<tr><td style="color:#8898aa;font-size:15px;line-height:18px">Receipt #1234-5678</td></tr>
<tr><td><table cellpadding="0" cellspacing="0" width="100%"><tr><td style="color:#525f7f;font-size:15px;line-height:24px;width:100%">Lamp x 1</td><td style="white-space:nowrap;text-align:right;color:#525f7f">€23.00</td></tr><tr><td style="font-weight:500"><strong>Paid</strong></td><td style="text-align:right"><strong>€23.00</strong></td></tr></table></td></tr></tbody></table></body></html>''',
    shows: ['Receipt from Lantern Shop', 'Lamp x 1', '€23.00'],
    hidden: false,
  ),
  Mail.html(
    'in the style of a security notice',
    '''<!DOCTYPE html><html lang="en"><head><meta name="format-detection" content="email=no"/><meta name="date=no"/><style nonce="x">.awl a {color: #FFFFFF; text-decoration: none;} .abml a {color: #000000; font-family: Roboto-Medium,Helvetica,Arial,sans-serif; font-weight: bold; text-decoration: none;} @media screen and (min-width: 600px) {.v2sp {padding: 6px 30px 0px;} .v2rsp {padding: 0px 10px;}} @media screen and (min-width: 600px) {.mdv2rw {padding: 40px 40px;}} </style><link href="//fonts.googleapis.com/css?family=Google+Sans" rel="stylesheet" type="text/css" nonce="x"/></head>
<body style="margin: 0; padding: 0;" bgcolor="#FFFFFF"><table width="100%" height="100%" style="min-width: 348px;" border="0" cellspacing="0" cellpadding="0" lang="en"><tr height="32" style="height: 32px;"><td></td></tr><tr align="center"><td><div itemscope itemtype="//schema.org/EmailMessage"></div>
<table border="0" cellspacing="0" cellpadding="0" style="padding-bottom: 20px; max-width: 516px; min-width: 220px;"><tr><td width="8" style="width: 8px;"></td><td><div style="border-style: solid; border-width: thin; border-color:#dadce0; border-radius: 8px; padding: 40px 20px;" align="center" class="mdv2rw">
<div style="font-family: 'Google Sans',Roboto,RobotoDraft,Helvetica,Arial,sans-serif;border-bottom: thin solid #dadce0; color: rgba(0,0,0,0.87); line-height: 32px; padding-bottom: 24px;text-align: center; word-break: break-word;"><div style="font-size: 24px;">New sign-in on a computer</div>
<table align="center" style="margin-top:8px;"><tr style="line-height: normal;"><td align="right" style="padding-right:8px;"><img width="20" height="20" style="width: 20px; height: 20px; vertical-align: sub; border-radius: 50%;;" src="https://img.lantern.example/a.png" alt=""></td><td><a style="font-family: 'Google Sans',Roboto; color: rgba(0,0,0,0.87); font-size: 14px; line-height: 20px;">ada@example.org</a></td></tr></table></div>
<div style="font-family: Roboto-Regular,Helvetica,Arial,sans-serif; font-size: 14px; color: rgba(0,0,0,0.87); line-height: 20px;padding-top: 20px; text-align: left;">If this was you, all is well.<div style="padding-top: 32px; text-align: center;"><a href="https://lantern.example/check" target="_blank" link-id="main-button-link" style="font-family: 'Google Sans',Roboto; line-height: 16px; color: #ffffff; font-weight: 400; text-decoration: none;font-size: 14px;display:inline-block;padding: 10px 24px;background-color: #4184F3; border-radius: 5px; min-width: 90px;">Check activity</a></div></div></div>
<div style="text-align: left;"><div style="font-family: Roboto-Regular; color: rgba(0,0,0,0.54); font-size: 11px; line-height: 18px; padding-top: 12px; text-align: center;"><div>You get this mail because of a change.</div><div style="direction: ltr;">&copy; 2026 Lantern</div></div></div></td></tr></table></td></tr></table></body></html>''',
    shows: ['New sign-in on a computer', 'Check activity', '2026 Lantern'],
    hidden: false,
  ),
  Mail.html(
    'in the style of an answer from the web',
    '''<div dir="ltr"><div>Sounds good!</div><div><br clear="all"></div><div><div dir="ltr" class="gmail_signature" data-smartmail="gmail_signature">Ada</div></div></div><br><div class="gmail_quote gmail_quote_container"><div dir="ltr" class="gmail_attr">On Mon, Bob &lt;<a href="mailto:bob@example.net">bob@example.net</a>&gt; wrote:<br></div><blockquote class="gmail_quote" style="margin:0px 0px 0px 0.8ex;border-left:1px solid rgb(204,204,204);padding-left:1ex"><div dir="ltr">Lunch at noon?</div></blockquote></div>''',
    shows: ['Sounds good!', 'Lunch at noon?'],
    hidden: false,
  ),
  Mail.html(
    'in the style of an office program on the web',
    '''<html><head><meta http-equiv="Content-Type" content="text/html; charset=utf-8"><style type="text/css" style="display:none;"> P {margin-top:0;margin-bottom:0;} </style></head><body dir="ltr"><div class="elementToProof" style="font-family: Aptos, Aptos_EmbeddedFont, Calibri, Helvetica, sans-serif; font-size: 12pt; color: rgb(0, 0, 0);">Dear all,</div><div id="appendonsend"></div><hr style="display:inline-block;width:98%" tabindex="-1"><div id="divRplyFwdMsg" dir="ltr"><font face="Calibri, sans-serif" style="font-size:11pt" color="#000000"><b>From:</b> Bob<br><b>Subject:</b> Plan</font><div>&nbsp;</div></div><div class="BodyFragment"><font size="2"><span style="font-size:11pt;"><div class="PlainText">The plan is ready.</div></span></font></div></body></html>''',
    shows: ['Dear all,', 'Plan', 'The plan is ready.'],
    hidden: false,
  ),
  Mail.html(
    'in the style of a shop with an order',
    '''<html><head><style type="text/css">$_reset body{font-family:"Amazon Ember",Arial,sans-serif}.rio_btn{cursor:pointer}@media only screen and (max-width: 640px){.rio_mobile{display:block !important}}</style></head><body style="font-family:Arial,sans-serif;background-color:rgb(255,255,255);margin:0px;padding:0px"><span style="display:none !important;font-size:0px;line-height:0px;max-height:0px;max-width:0px;opacity:0;overflow:hidden;visibility:hidden;mso-hide:all">Your order</span>
<table style="width:100%;max-width:640px;margin:0 auto;border-spacing:0"><tr><td style="background-color:#232f3e;padding:12px;color:#ffffff;font-size:18px">Thank you, Ada</td></tr><tr><td><table role="presentation" style="width:100%"><tr><td style="width:120px"><img src="https://img.lantern.example/p.jpg" width="110" alt="Lamp" style="display:block;object-fit:contain"></td><td style="vertical-align:top;font-size:15px;color:#0f1111"><a href="https://lantern.example/p" style="color:#0f1111;text-decoration:none">Lamp, green</a><div style="color:#565959">Quantity: 1</div><div><span style="font-size:18px;line-height:24px"><sup style="font-size:11px;position:relative;top:-.3em">€</sup>23<sup style="font-size:11px">00</sup></span></div></td></tr></table></td></tr></table></body></html>''',
    shows: ['Thank you, Ada', 'Lamp, green', 'Quantity: 1'],
    hidden: true,
  ),
  Mail.html(
    'in the style of a letter to subscribers',
    '''<html style="scrollbar-width: thin;"><head><style>@media all and (-ms-high-contrast: none), (-ms-high-contrast: active) { .typography .image img {width: 100%} } @media screen and (max-width: 650px) { .typography .captioned-image-container {margin: 0} } @media (prefers-color-scheme: dark) { .d { color: #fff } }</style></head><body class="email-body" style="margin: 0;padding: 0;font-size: 16px"><img src="https://tracker.example/open" alt="" width="1" height="1" border="0" style="height:1px !important;width:1px !important;border-width:0 !important;margin-top:0 !important;margin-bottom:0 !important;padding:0">$_preheader
<table class="email-body-container" role="presentation" width="100%" border="0" cellspacing="0" cellpadding="0"><tbody><tr><td></td><td class="content" width="550"><h1 class="post-title published" style="line-height: 1.16em;margin: 0;font-size: 32px;font-weight: bold"><a href="https://lantern.example/p/1" style="color: rgb(54,55,55);text-decoration: none">On lamps</a></h1><div style="font-size: 11px;line-height: 20px;letter-spacing: .2px;color: rgb(119,119,119);text-transform: uppercase">Dec 1</div><div class="body markup" dir="auto" style="text-align: initial;font-size: 16px;line-height: 26px;width: 100%;word-break: break-word"><p style="margin: 0 0 20px 0;color: rgb(54,55,55);line-height: 26px;font-size: 16px"><span>They shine.</span></p><div><hr style="margin: 32px 0;padding: 0;height: 1px;background: #e6e6e6;border: none"></div></div></td><td></td></tr></tbody></table></body></html>''',
    shows: ['On lamps', 'They shine.'],
    hidden: true,
  ),
  Mail.html(
    'in the style of a parcel service',
    '''<!DOCTYPE html PUBLIC "-//W3C//DTD HTML 4.01 Transitional//EN" "http://www.w3.org/TR/html4/loose.dtd"><html><head><style type="text/css">$_reset @font-face{font-family:'Delivery';font-weight:400;font-style:normal;mso-font-alt:'Arial';src:url('https://fonts.lantern.example/d.woff') format('woff')}h1,h2,p{margin:0}@media only screen and (max-width:639px){.hide{display:none!important}*[class=full]{width:100%!important}}</style></head><body style="background-color:#ebebeb" leftmargin="0" topmargin="0"><table bgcolor="#ffcc00" width="640" align="center"><tr><td height="60" style="font-size:0;line-height:0"><img src="https://img.lantern.example/logo.gif" alt="Parcels" width="150" height="21" style="display:block;color:#d40511;font-size:16px"></td></tr></table><table bgcolor="#ffffff" width="640" align="center"><tr><td style="padding:20px;font-family:Delivery,Arial;font-size:16px;line-height:22px;color:#323232"><b>Your parcel comes today</b><br>Between 10 and 12</td></tr><tr><td align="center"><table bgcolor="#d40511" style="border-radius:4px"><tr><td height="40" style="padding:0 20px;font-size:16px"><a href="https://lantern.example/t" style="color:#ffffff;text-decoration:none;display:block;line-height:40px">Follow it</a></td></tr></table></td></tr></table></body></html>''',
    shows: ['Parcels', 'Your parcel comes today', 'Follow it'],
    hidden: false,
  ),
  Mail.html(
    'in the style of a picture with words over it',
    '''<!doctype html><html><head><style>$_reset .hero{background-size:cover}</style></head><body><div style="margin:0 auto;max-width:600px"><table role="presentation" style="width:100%"><tr><td class="hero" background="https://img.lantern.example/h.jpg" style="background:#2a3448 url('https://img.lantern.example/h.jpg') no-repeat center center / cover;background-position:center center;background-repeat:no-repeat;padding:100px 0;vertical-align:middle"><div style="font-size:45px;line-height:45px;color:#ffffff">Winter sale</div></td></tr></table></div></body></html>''',
    shows: ['Winter sale'],
    // A picture that is not there could hide it as well.
    hidden: true,
  ),
  Mail.html(
    'in the style of a calendar service',
    '''<html><head><style>body, html {font-family: Roboto, Helvetica, Arial, sans-serif;}body {margin: 0; padding: 0; -webkit-font-smoothing: antialiased; -webkit-text-size-adjust: 100%; -ms-text-size-adjust: 100%;}.main-container-inner,.info-bar-inner {padding: 12px 16px !important;}@media only screen and (max-width:580px) {.main-container-responsive {width: 100% !important;}} .prevent-link a {color: inherit !important; text-decoration: none !important; font-size: inherit !important;}</style><style>.appointment-buttons .grey-button-text, .appointment-buttons .grey-button-text span {color: #5f6368 !important;} @media print {.no-print {display: none;}}</style></head><body><span itemscope itemtype="http://schema.org/InformAction"><span style="display:none" itemprop="about" itemscope><meta itemprop="description" content="Invitation from Ada"/></span></span>
<table border="0" cellpadding="0" cellspacing="0" role="presentation" align="center" style="width:100%;" class="body-container"><tbody><tr><td align="left"><h2 class="primary-text" style="font-size: 14px;color: #3c4043; text-decoration: none;font-weight: 700;-webkit-font-smoothing: antialiased;margin: 0; padding: 0;">When</h2><span>Tuesday, 10:00</span></td></tr><tr><td><h2 style="font-size:14px;margin:0">Guests</h2><div style="padding-bottom: 4px; text-align: left; color: #3c4042;"><a class="primary-text underline-on-hover" style="display: inline-block;color: #3c4043; text-decoration: none;font-weight: 700" href="mailto:bob@example.net">bob@example.net</a></div></td></tr></tbody></table></body></html>''',
    shows: ['When', 'Tuesday, 10:00', 'bob@example.net'],
    hidden: false,
  ),
  Mail.html(
    'in the style of a program for tasks',
    '''<!DOCTYPE html><html><body style="font-family:-apple-system,BlinkMacSystemFont,sans-serif;color:#172b4d;background:#f4f5f7"><div style="max-width:560px;margin:24px auto;background:#fff;border:1px solid #dfe1e6;border-radius:3px;padding:24px"><p style="margin-top:0"><strong>Bob</strong> gave you a task</p><h2 style="font-size:20px;line-height:24px;font-weight:500;letter-spacing:-0.01em"><a href="https://lantern.example/T-1" style="color:#0052cc">T-1 Write the manual</a></h2><table style="border-collapse:collapse"><tr><th style="text-align:left;padding:4px 12px 4px 0;color:#5e6c84;font-weight:400">State</th><td><span style="background:#dfe1e6;color:#42526e;border-radius:3px;font-size:11px;font-weight:700;padding:2px 4px;text-transform:uppercase;display:inline-block">Open</span></td></tr><tr><th style="text-align:left;color:#5e6c84">Due</th><td>12 Dec</td></tr></table><pre style="background:#f4f5f7;padding:12px;white-space:pre-wrap;overflow-x:auto"><code>make book</code></pre></div></body></html>''',
    shows: ['Bob gave you a task', 'State\tOpen', 'make book'],
    hidden: false,
  ),
  Mail.html(
    'in the style of a community',
    '''<html><head><style>$_reset @import url('https://fonts.googleapis.com/css2?family=Inter:wght@400;600&display=swap');.button:hover{opacity:.9}a:visited{color:#0a66c2}</style></head><body style="padding:0;margin:0 auto;background-color:#f3f2f0">$_preheader<table width="100%" cellspacing="0" cellpadding="0" align="center" bgcolor="#f3f2f0"><tr><td><table style="max-width:512px;margin:0 auto;padding:0" bgcolor="#ffffff"><tr><td style="padding:16px 24px"><img src="https://img.lantern.example/b.png" alt="Bob" width="72" height="72" style="border-radius:50%;outline:none;-ms-interpolation-mode:bicubic"><h2 style="margin:0;color:#262626;font-weight:400;font-size:24px;line-height:1.333">Bob wrote to you</h2><p style="margin:0;font-weight:400;font-size:16px;line-height:1.5;color:#4c4c4c;-webkit-line-clamp:3;display:-webkit-box;-webkit-box-orient:vertical;overflow:hidden">Shall we meet?</p><a class="button" href="https://lantern.example/m" style="display:inline-block;padding:8px 16px;border-radius:24px;background-color:#0a66c2;border:1px solid #0a66c2;color:#ffffff">Answer</a></td></tr></table></td></tr></table></body></html>''',
    shows: ['Bob wrote to you', 'Shall we meet?', 'Answer'],
    hidden: true,
  ),
];
