$ErrorActionPreference = 'Stop'
[Console]::InputEncoding = [Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
. (Join-Path $PSScriptRoot 'forms.ps1')
$exePath = Join-Path $PSScriptRoot 'DeskBrowser.exe'
$protocols = @('2025-11-25','2025-06-18','2025-03-26','2024-11-05')
$definitions = @(
    @{name='list_controls'; description='List visible editable web fields, actionable buttons, checkboxes, options and expandable combos. Returns page_url, id, name and action for each control. Password fields are omitted.'; inputSchema=@{type='object';properties=@{};additionalProperties=$false}},
    @{name='act_on_control'; description='Perform one requested action on a listed control. Pass its exact page_url, id, name and action. For fill supply text; replace=true explicitly permits replacing existing text. For check supply checked. Pressing a button can submit or publish; check the intended effect first. After expand or navigation list controls again.'; inputSchema=@{type='object';properties=@{page_url=@{type='string'};id=@{type='string'};name=@{type='string'};action=@{type='string';enum=@('fill','press','check','expand','select')};text=@{type='string';maxLength=16000};replace=@{type='boolean'};checked=@{type='boolean'}};required=@('page_url','id','name','action');additionalProperties=$false}},
    @{name='page_status'; description='Fast current browser tab title and URL. Use for navigation confirmation when links are unnecessary.'; inputSchema=@{type='object';properties=@{};additionalProperties=$false}},
    @{name='read_page'; description='Read the title, URL and web links in the active tab of the visible Desk Browser.'; inputSchema=@{type='object';properties=@{};additionalProperties=$false}},
    @{name='open_link'; description='Activate a hyperlink of the current page. Supply exact page_url and url from read_page.'; inputSchema=@{type='object';properties=@{url=@{type='string'};page_url=@{type='string'}};required=@('page_url','url');additionalProperties=$false}},
    @{name='open_category'; description='Follow a category link in the current visible Kwork tab. Use the exact URL returned by read_page.'; inputSchema=@{type='object';properties=@{url=@{type='string'}};required=@('url');additionalProperties=$false}},
    @{name='list_draft_fields'; description='List visible named Kwork draft editors or supported Kwork profile editors, without reading field values.'; inputSchema=@{type='object';properties=@{};additionalProperties=$false}},
    @{name='fill_draft_field'; description='Fill an empty, visible Kwork draft or supported profile editor by exact accessible name and page URL.'; inputSchema=@{type='object';properties=@{name=@{type='string'};page_url=@{type='string'};text=@{type='string';minLength=1;maxLength=16000}};required=@('name','page_url','text');additionalProperties=$false}}
)

function Read-DeskPage($toolName, $arguments) {
    $windows = @(Get-Process -Name DeskBrowser -ErrorAction SilentlyContinue | Where-Object {$_.Path -eq $exePath -and $_.MainWindowHandle -ne 0})
    if ($windows.Count -ne 1) { throw 'Open exactly one Desk Browser 1.2 window.' }
    $window = [Windows.Automation.AutomationElement]::FromHandle($windows[0].MainWindowHandle)
    $scope = [Windows.Automation.TreeScope]::Descendants
    $typeProperty = [Windows.Automation.AutomationElement]::ControlTypeProperty
    $docCondition = [Windows.Automation.PropertyCondition]::new($typeProperty,[Windows.Automation.ControlType]::Document)
    if ($toolName -eq 'page_status' -and $script:lastWindow -eq $windows[0].MainWindowHandle -and $script:lastDocument) {
        try {
            $cached=$script:lastDocument
            if (!$cached.Current.IsOffscreen) {
                $currentUrl=$cached.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value
                if (($currentUrl -match '^https?://' -or $currentUrl -eq 'about:blank') -and $cached.Current.Name -ceq $windows[0].MainWindowTitle) {
                    return @{title=$cached.Current.Name;url=$currentUrl}
                }
            }
        } catch [Windows.Automation.ElementNotAvailableException] {} catch { $script:lastDocument=$null }
    }
    $documents = @($window.FindAll($scope,$docCondition) | Where-Object {!$_.Current.IsOffscreen -and $_.Current.AutomationId -eq 'RootWebArea'})
    if ($documents.Count -ne 1) { throw 'Cannot identify a unique active web page.' }
    $doc = $documents[0]
    $script:lastDocument=$doc; $script:lastWindow=$windows[0].MainWindowHandle
    $valuePattern = [Windows.Automation.ValuePattern]::Pattern
    $pageUrl = $doc.GetCurrentPattern($valuePattern).Current.Value
    if ($pageUrl -notmatch '^https?://' -and $pageUrl -ne 'about:blank') {throw 'Select a web page.'}
    if ($toolName -in @('open_category','list_draft_fields','fill_draft_field') -and $pageUrl -notmatch '^https://kwork\.ru/') {throw 'This tool requires Kwork.'}
    if ($toolName -eq 'open_link' -and $arguments.page_url -cne $pageUrl) {throw 'Active page changed. Read it again.'}
    if ($toolName -eq 'page_status') {return @{title=$doc.Current.Name;url=$pageUrl}}
    if ($toolName -in @('list_controls','act_on_control')) {return Invoke-FormTool $doc $pageUrl $toolName $arguments}

    if ($toolName -in @('list_draft_fields','fill_draft_field')) {
        $profile = $pageUrl -cmatch '^https://kwork\.ru/settings/?(?:\?[^#]*)?(?:#profile)?$'
        $allowedName = if ($profile) {
            '^(Вы по специальности|Информация о вас|Навыки,\s*опыт,\s*специализация(?:\.{3}|…)?)$'
        } else {
            '^(Название|Заголовок|Описание)( кворка| услуги)?\s*\*?$'
        }
        $listed=Invoke-FormTool $doc $pageUrl 'list_controls' @{}
        $fields=@($listed.controls | Where-Object {$_.action -eq 'fill' -and $_.name -match $allowedName})
        if ($toolName -eq 'list_draft_fields') {
            return @{url=$pageUrl;fields=@($fields | ForEach-Object {$_.name})}
        }
        $matchesByName=@($fields | Where-Object {$_.name -ceq $arguments.name})
        if ($arguments.page_url -cne $pageUrl -or $matchesByName.Count -ne 1) {throw 'Refresh list_draft_fields and select one unique editor.'}
        if ($arguments.text -isnot [string] -or !$arguments.text.Trim() -or $arguments.text.Length -gt 16000) {throw 'Expected 1 to 16000 characters.'}
        $target=$matchesByName[0]
        $null=Invoke-FormTool $doc $pageUrl 'act_on_control' @{page_url=$pageUrl;id=$target.id;name=$target.name;action='fill';text=$arguments.text}
        return @{filled=$arguments.name;url=$pageUrl}
    }
    $linkCondition = [Windows.Automation.PropertyCondition]::new($typeProperty,[Windows.Automation.ControlType]::Hyperlink)
    # Fetch each link's name and URL in the same UI Automation request.
    $cache=[Windows.Automation.CacheRequest]::new()
    $cache.Add([Windows.Automation.AutomationElement]::NameProperty)
    $cache.Add([Windows.Automation.ValuePattern]::ValueProperty)
    $activation=$cache.Activate()
    try {$links=$doc.FindAll($scope,$linkCondition)} finally {$activation.Dispose()}
    $activated=$false
    $items = @(foreach ($el in $links) {
        $href=$el.GetCachedPropertyValue([Windows.Automation.ValuePattern]::ValueProperty,$true)
        if ($href -isnot [string] -or $href -notmatch '^https?://') {continue}
        if ($toolName -eq 'open_category' -and $href -cnotmatch '^https://kwork\.ru/categories/[a-zA-Z0-9_/-]+$') {continue}
        if ($toolName -in @('open_category','open_link') -and $arguments.url -ceq $href) {
            if ($el.GetCurrentPattern($valuePattern).Current.Value -cne $href) {throw 'Link changed. Read the page again.'}
            $el.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
            $activated=$true
            break
        }
        @{name=$el.Cached.Name;url=$href}
    })
    if ($activated) {
        return @{requested=$href;status='Link activated; confirm with page_status.'}
    }
    if ($toolName -eq 'open_category') {throw 'This category link is absent from the active page.'}
    if ($toolName -eq 'open_link') {throw 'Link absent from this page.'}
    return @{title=$doc.Current.Name;url=$pageUrl;links=$items;categories=@($items | Where-Object {$_.url -cmatch '^https://kwork\.ru/categories/[a-zA-Z0-9_/-]+$'})}
}

while ($null -ne ($line=[Console]::ReadLine())) {
    $request=$null
    try {
        $request=ConvertFrom-Json -InputObject $line
        if ($null -eq $request.id) {continue}
        $response=@{jsonrpc='2.0';id=$request.id}
        switch -Exact ($request.method) {
            'initialize' {
                $version=$request.params.protocolVersion
                if ($version -notin $protocols) {$version=$protocols[0]}
                $response.result=@{protocolVersion=$version;capabilities=@{tools=@{}};serverInfo=@{name='desk-browser';version='1.2.0'}}
            }
            'ping' {$response.result=@{}}
            'tools/list' {$response.result=@{tools=$definitions}}
            'tools/call' {
                if ($request.params.name -notin $definitions.name) { throw 'Unknown tool' }
                try {
                    $result=Read-DeskPage $request.params.name $request.params.arguments
                    $response.result=@{content=@(@{type='text';text=(ConvertTo-Json $result -Depth 6 -Compress)})}
                } catch {$response.result=@{isError=$true;content=@(@{type='text';text=$_.Exception.Message})}}
            }
            default {$response.error=@{code=-32601;message='Method not found'}}
        }
    } catch {$response=@{jsonrpc='2.0';id=$request.id;error=@{code=-32600;message='Invalid request'}}}
    [Console]::WriteLine((ConvertTo-Json $response -Depth 12 -Compress))
}
