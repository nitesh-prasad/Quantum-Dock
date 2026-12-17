; Shared frame for the Settings pages (General / Style / About).
; Each page sets Page=General|Style|About in its [Variables] before including this file.

[Variables]
PanelW=470
PanelH=352
Accent=124,92,255
Field=66,62,78
Muted=150,146,160

; ---------------- Styles ----------------

[sNav]
FontFace=Segoe UI Light
FontSize=18
FontColor=250,250,250
StringAlign=Center
AntiAlias=1
X=64
SolidColor=0,0,0,1

[sLabel]
X=262
FontFace=Segoe UI
FontSize=11
FontColor=250,250,250
StringAlign=Right
AntiAlias=1

[sHint]
FontFace=Segoe UI
FontSize=8
FontColor=#Muted#
AntiAlias=1

[sField]
X=278
H=18
FontFace=Segoe UI
FontSize=10
FontColor=250,250,250
StringAlign=Left
SolidColor=#Field#
Padding=6,2,6,2
AntiAlias=1
DynamicVariables=1
MouseOverAction=[!SetOption #CURRENTSECTION# SolidColor 92,86,108][!UpdateMeter #CURRENTSECTION#][!Redraw]
MouseLeaveAction=[!SetOption #CURRENTSECTION# SolidColor #Field#][!UpdateMeter #CURRENTSECTION#][!Redraw]


; ---------------- Frame ----------------

[MeterBackground]
Meter=Shape
Shape=Rectangle 1.5,1.5,(#PanelW#-3),(#PanelH#-3),18 | Fill Color 36,32,46 | StrokeWidth 2 | Stroke Color 90,86,104

[MeterSidebarLine]
Meter=Image
X=128
Y=12
W=1
H=(#PanelH#-24)
SolidColor=70,66,82

[MeterStringGeneral]
Meter=String
MeterStyle=sNav
Y=18
Text=General
LeftMouseUpAction=[!ActivateConfig "#ROOTCONFIG#\Settings" "General.ini"]

[MeterStringStyle]
Meter=String
MeterStyle=sNav
Y=56
Text=Style
LeftMouseUpAction=[!ActivateConfig "#ROOTCONFIG#\Settings" "Style.ini"]

[MeterStringAbout]
Meter=String
MeterStyle=sNav
Y=94
Text=About
LeftMouseUpAction=[!ActivateConfig "#ROOTCONFIG#\Settings" "About.ini"]

[MeterStringClose]
Meter=String
MeterStyle=sNav
Y=132
FontColor=239,83,80
Text=Close
LeftMouseUpAction=[!DeactivateConfig]

[MeterStringAddApp]
Meter=String
MeterStyle=sNav
Y=(#PanelH#-92)
FontSize=10
FontFace=Segoe UI
SolidColor=#Accent#
Padding=10,4,10,4
Text=+ Add app...
LeftMouseUpAction=[!CommandMeasure MeasureAddApp "Run" "#ROOTCONFIG#"]

[MeterStringEditList]
Meter=String
MeterStyle=sNav
Y=(#PanelH#-60)
FontSize=9
FontFace=Segoe UI
FontColor=#Muted#
Text=Manage apps
LeftMouseUpAction=[!CommandMeasure MeasureEditApps "Run" "#ROOTCONFIG#"]

[MeterStringCredits]
Meter=String
MeterStyle=sNav
Y=(#PanelH#-30)
FontSize=8
FontFace=Segoe UI Light
Text=Creator: nitesh-prasad
LeftMouseUpAction=[https://www.deviantart.com/nitesh-prasad]

[MeasureActivePage]
Measure=String
String=#Page#
IfMatch=General
IfMatchAction=[!SetOption MeterStringGeneral StringStyle Bold]
IfMatch2=Style
IfMatchAction2=[!SetOption MeterStringStyle StringStyle Bold]
IfMatch3=About
IfMatchAction3=[!SetOption MeterStringAbout StringStyle Bold]
