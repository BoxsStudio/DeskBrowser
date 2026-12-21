# UI Automation references are resolved against the current document on each call.
$controlTypes = @('Edit','Group','Button','CheckBox','RadioButton','ComboBox','ListItem')
$controlConditions = foreach ($kind in $controlTypes) {
    [Windows.Automation.PropertyCondition]::new(
        [Windows.Automation.AutomationElement]::ControlTypeProperty,
        [Windows.Automation.ControlType]::$kind)
}
$formCondition = [Windows.Automation.AndCondition]::new(
    [Windows.Automation.OrCondition]::new([Windows.Automation.Condition[]]$controlConditions),
    [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::IsOffscreenProperty,$false),
    [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::IsEnabledProperty,$true))

function Test-RichEditor($element) {
    if (!$element -or $element.Current.ControlType -ne [Windows.Automation.ControlType]::Group -or !$element.Current.IsKeyboardFocusable) {return $false}
    $pattern=$null
    if (!$element.TryGetCurrentPattern([Windows.Automation.TextPattern]::Pattern,[ref]$pattern)) {return $false}
    $readOnly=$pattern.DocumentRange.GetAttributeValue([Windows.Automation.TextPattern]::IsReadOnlyAttribute)
    return ($readOnly -is [bool] -and !$readOnly)
}

function Get-EditorLabel($element) {
    if ($element.Current.Name) {return $element.Current.Name}
    $walker=[Windows.Automation.TreeWalker]::ControlViewWalker
    $previous=$walker.GetPreviousSibling($element)
    if ($previous -and $previous.Current.ControlType -eq [Windows.Automation.ControlType]::Text) {return $previous.Current.Name}
    $next=$walker.GetNextSibling($element)
    if (Test-BackingField $next $element) {return $next.Current.Name}
    return ''
}

function Test-BackingField($field,$previous) {
    if (!$field -or $field.Current.ControlType -ne [Windows.Automation.ControlType]::Edit) {return $false}
    if (!(Test-RichEditor $previous)) {return $false}
    return ($field.Current.ClassName -match '(?:^|\s)trumbowyg-textarea(?:\s|$)' -or
        !$field.Current.IsKeyboardFocusable -or $field.Current.BoundingRectangle.IsEmpty)
}

function Get-EditorText($range) {
    # Chromium terminates the accessibility range with a paragraph boundary.
    return ($range.GetText(-1).Replace("`r`n","`n").Replace("`r","`n") -creplace '\n$','')
}

function Set-RichEditorText($element,$text,$replace) {
    Add-Type -AssemblyName System.Windows.Forms
    if (!('DeskEditorKeys' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class DeskEditorKeys {
    [StructLayout(LayoutKind.Sequential)]
    struct Keyboard { public ushort key, scan; public uint flags, time; public UIntPtr extra; }
    [StructLayout(LayoutKind.Sequential)]
    struct Mouse { public int x,y; public uint data,flags,time; public UIntPtr extra; }
    [StructLayout(LayoutKind.Explicit)]
    struct Payload { [FieldOffset(0)] public Keyboard keyboard; [FieldOffset(0)] public Mouse mouse; }
    [StructLayout(LayoutKind.Sequential)]
    struct Input { public uint type; public Payload data; }
    [DllImport("user32.dll")] static extern uint SendInput(uint n, Input[] input, int size);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    static Input Key(ushort code, bool up) {
        var i=new Input(); i.type=1; i.data.keyboard.key=code; i.data.keyboard.flags=up?2u:0u; return i;
    }
    public static void Replace(bool paste) {
        var keys=paste ? new[]{Key(17,false),Key(86,false),Key(86,true),Key(17,true)}
                       : new[]{Key(8,false),Key(8,true)};
        if (SendInput((uint)keys.Length,keys,Marshal.SizeOf(typeof(Input)))!=keys.Length)
            throw new InvalidOperationException("Keyboard input did not complete.");
    }
}
'@
    }
    $pattern=$element.GetCurrentPattern([Windows.Automation.TextPattern]::Pattern)
    $before=Get-EditorText $pattern.DocumentRange
    if ($before.Length -and !$replace) {throw 'Field contains text. Specify replace=true to replace it.'}
    $expected=$text.Replace("`r`n","`n").Replace("`r","`n")
    $element.SetFocus()
    $range=$pattern.DocumentRange
    if ((Get-EditorText $range) -cne $before) {throw 'Editor changed before input.'}
    $range.Select()
    $clipboard=[Windows.Forms.Clipboard]
    if ($text.Length) {
        $saved=$clipboard::GetDataObject()
        $paste=[Windows.Forms.DataObject]::new()
        $paste.SetText($text)
        $tag=[guid]::NewGuid().ToString()
        $paste.SetData('DeskBrowserPaste',$tag)
        $clipboard::SetDataObject($paste,$true)
    }
    try {
        if (![Windows.Automation.Automation]::Compare($element,[Windows.Automation.AutomationElement]::FocusedElement)) {throw 'Editor did not receive focus.'}
        if ([DeskEditorKeys]::GetForegroundWindow() -ne $script:lastWindow) {throw 'Bring Desk Browser to the foreground and retry.'}
        [DeskEditorKeys]::Replace([bool]$text.Length)
        for ($attempt=0;$attempt -lt 30;$attempt++) {
            Start-Sleep -Milliseconds 50
            if ((Get-EditorText $pattern.DocumentRange) -ceq $expected) {return}
        }
        throw 'Visible editor differs after input. Inspect it before retrying.'
    } finally {
        if ($text.Length -and $clipboard::GetData('DeskBrowserPaste') -eq $tag) {
            if ($saved) {$clipboard::SetDataObject($saved,$true)} else {$clipboard::Clear()}
        }
    }
}

function Get-ControlAction($element,$kind) {
    $pattern=$null
    switch ($kind) {
        'Edit' {
            if (Test-BackingField $element ([Windows.Automation.TreeWalker]::ControlViewWalker.GetPreviousSibling($element))) {return}
            if ($element.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern,[ref]$pattern) -and !$pattern.Current.IsReadOnly) {return 'fill'}
        }
        'Group' {if (Test-RichEditor $element) {return 'fill'}}
        'Button' {
            if ($element.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$pattern)) {return 'press'}
        }
        'CheckBox' {
            if ($element.TryGetCurrentPattern([Windows.Automation.TogglePattern]::Pattern,[ref]$pattern)) {return 'check'}
        }
        'ComboBox' {
            if ($element.TryGetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern,[ref]$pattern)) {return 'expand'}
        }
        default {
            if ($element.TryGetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern,[ref]$pattern)) {return 'select'}
        }
    }
}

function Invoke-FormTool($doc,$pageUrl,$name,$argsObject) {
    if ($name -eq 'act_on_control' -and $argsObject.page_url -cne $pageUrl) {throw 'Page changed; list controls again.'}
    $documentId=$doc.GetRuntimeId() -join '.'
    $controls=[Collections.Generic.List[object]]::new()
    foreach ($element in $doc.FindAll([Windows.Automation.TreeScope]::Descendants,$formCondition)) {
        if ($element.Current.IsPassword) {continue}
        $kind=$element.Current.ControlType.ProgrammaticName.Substring(12)
        $action=Get-ControlAction $element $kind
        if (!$action) {continue}
        $id=$documentId + '/' + ($element.GetRuntimeId() -join '.')
        $label=$element.Current.Name
        if ($kind -eq 'Group') {$label=Get-EditorLabel $element}
        if ($name -eq 'list_controls') {
            $controls.Add(@{id=$id;role=$kind;name=$label;action=$action})
            continue
        }
        if ($argsObject.id -cne $id) {continue}
        if ($argsObject.name -cne $label -or $argsObject.action -cne $action) {throw 'Control changed; list controls again.'}
        switch ($action) {
            'fill' {
                if ($argsObject.text -isnot [string] -or $argsObject.text.Length -gt 16000) {throw 'Expected text up to 16000 characters.'}
                if ($kind -eq 'Group') {
                    Set-RichEditorText $element $argsObject.text ($argsObject.replace -is [bool] -and $argsObject.replace)
                    break
                }
                $field=$element.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
                if ($field.Current.Value -and $argsObject.replace -ne $true) {throw 'Field contains text. Set replace=true to explicitly replace it.'}
                $field.SetValue($argsObject.text)
                if ($field.Current.Value -cne $argsObject.text) {throw 'The site changed the value; inspect before retrying.'}
            }
            'press' {$element.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()}
            'select' {$element.GetCurrentPattern([Windows.Automation.SelectionItemPattern]::Pattern).Select()}
            'expand' {$element.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()}
            'check' {
                if ($argsObject.checked -isnot [bool]) {throw 'Specify checked as true or false.'}
                $toggle=$element.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)
                $desired=if ($argsObject.checked) {'On'} else {'Off'}
                if ($toggle.Current.ToggleState.ToString() -ne $desired) {$toggle.Toggle()}
                if ($toggle.Current.ToggleState.ToString() -ne $desired) {throw 'Check state differs; inspect before retrying.'}
            }
        }
        return @{action=$action;name=$label;page_url=$pageUrl}
    }
    if ($name -eq 'act_on_control') {throw 'Control unavailable; list controls again.'}
    return @{page_url=$pageUrl;controls=$controls}
}
