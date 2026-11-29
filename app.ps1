# 像素去背 v4（侧栏 · 可换背景）— PowerShell + WinForms 前端，Python 去背后端
# 视觉：左侧窄栏放功能区，右侧整块露出 ComfyUI 生成的像素画；4 套背景可切换
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$script:Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:Assets = Join-Path $script:Root 'assets'
$script:ThemesDir = Join-Path $script:Assets 'themes'
function Resolve-Python {
    param([string]$Cfg)
    if ($Cfg -and (Test-Path $Cfg)) { return $Cfg }
    $cand = @(
        "$env:USERPROFILE\Downloads\ComfyUI_windows_portable\python_embeded\python.exe",
        "$env:LOCALAPPDATA\Programs\Python\Python312\python.exe",
        "$env:LOCALAPPDATA\Programs\Python\Python311\python.exe"
    )
    foreach ($c in $cand) { if (Test-Path $c) { return $c } }
    foreach ($c in @('python', 'py')) {
        $cmd = Get-Command $c -ErrorAction SilentlyContinue
        if ($cmd) {
            if ($c -eq 'py') { return ($cmd.Source + ' -3') }
            return $cmd.Source
        }
    }
    return $null
}
$script:Py = Resolve-Python $script:Cfg.py
$script:Cli = Join-Path $script:Root 'matte_cli.py'
$script:CfgFile = Join-Path $script:Root 'settings.json'
$script:OutDefault = Join-Path $env:USERPROFILE 'Desktop\像素素材\导出'
$script:ImgExt = @('.png', '.jpg', '.jpeg', '.webp', '.bmp')
$script:Running = $false
$script:barMax = 1
$script:barVal = 0
$script:bgImg = $null
$script:themeKey = 'cabin'

if (-not (Test-Path $script:Py)) {
    [Windows.Forms.MessageBox]::Show("找不到 Python：`n$($script:Py)`n`n请确认 ComfyUI 目录还在。", '像素去背', 'OK', 'Error') | Out-Null
    return
}

# ---------------- 调色板（暖木色） ----------------
$cBack    = [Drawing.Color]::FromArgb(18, 14, 11)
$cPanel   = [Drawing.Color]::FromArgb(21, 16, 12)
$cPanelHi = [Drawing.Color]::FromArgb(28, 21, 16)
$cField   = [Drawing.Color]::FromArgb(12, 9, 7)
$cLine    = [Drawing.Color]::FromArgb(78, 60, 44)
$cLineDim = [Drawing.Color]::FromArgb(50, 38, 28)
$cText    = [Drawing.Color]::FromArgb(240, 231, 217)
$cDim     = [Drawing.Color]::FromArgb(168, 150, 130)
$cAmber   = [Drawing.Color]::FromArgb(235, 178, 104)
$cAmberDp = [Drawing.Color]::FromArgb(186, 124, 54)
$cBtn     = [Drawing.Color]::FromArgb(34, 26, 20)
$cBtnOver = [Drawing.Color]::FromArgb(50, 38, 28)
$cRun     = [Drawing.Color]::FromArgb(150, 96, 40)
$cRunOver = [Drawing.Color]::FromArgb(178, 118, 52)
$cOn      = [Drawing.Color]::FromArgb(58, 42, 26)

$script:UIFont = New-Object Drawing.Font('Microsoft YaHei UI', 9)
$script:Mono = New-Object Drawing.Font('Consolas', 8.5)

# ---------------- 主题定义 ----------------
$script:Themes = @(
    @{ key = 'cabin'; name = '木屋' },
    @{ key = 'sunset'; name = '夕阳' },
    @{ key = 'room'; name = '卧室' },
    @{ key = 'lantern'; name = '灯林' }
)

$form = New-Object Windows.Forms.Form
$form.Text = '像素去背  ·  Pixel Matte v4'
$form.ClientSize = New-Object Drawing.Size(1180, 800)
$form.StartPosition = 'CenterScreen'
$form.BackColor = $cBack
$form.ForeColor = $cText
$form.Font = $script:UIFont
$form.MinimumSize = New-Object Drawing.Size(1196, 839)
$form.MaximumSize = New-Object Drawing.Size(1196, 839)
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false
$icoPath = Join-Path $script:Root 'pixelmatte.ico'
if (Test-Path $icoPath) { $form.Icon = New-Object Drawing.Icon($icoPath) }

# ---------------- 左侧栏 ----------------
$rail = New-Object Windows.Forms.Panel
$rail.Dock = 'Left'
$rail.Width = 400
$rail.BackColor = $cPanel
$rail.add_Paint({
    param($s, $e)
    $p = New-Object Drawing.Pen $cLine, 1
    $e.Graphics.DrawLine($p, $s.Width - 1, 0, $s.Width - 1, $s.Height)
    $p.Dispose()
})
$form.Controls.Add($rail)

$lblTitle = New-Object Windows.Forms.Label
$lblTitle.Text = '像 素 去 背'
$lblTitle.Font = New-Object Drawing.Font('Microsoft YaHei UI', 18, [Drawing.FontStyle]::Bold)
$lblTitle.ForeColor = [Drawing.Color]::FromArgb(255, 246, 232)
$lblTitle.AutoSize = $true
$lblTitle.Location = New-Object Drawing.Point(22, 20)
$rail.Controls.Add($lblTitle)

$lblSub = New-Object Windows.Forms.Label
$lblSub.Text = 'Pixel Matte v4   ·   拖图进来 → 导出透明 PNG'
$lblSub.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8.5)
$lblSub.ForeColor = $cAmber
$lblSub.AutoSize = $true
$lblSub.Location = New-Object Drawing.Point(24, 60)
$rail.Controls.Add($lblSub)

$lblHint = New-Object Windows.Forms.Label
$lblHint.Text = '把图片 / 文件夹拖到窗口任意位置'
$lblHint.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8)
$lblHint.ForeColor = $cDim
$lblHint.AutoSize = $true
$lblHint.Location = New-Object Drawing.Point(24, 92)
$rail.Controls.Add($lblHint)

function New-Box([int]$x, [int]$y, [int]$w, [int]$h) {
    $b = New-Object Windows.Forms.Panel
    $b.Location = New-Object Drawing.Point($x, $y)
    $b.Size = New-Object Drawing.Size($w, $h)
    $b.BackColor = $cField
    $b.add_Paint({
        param($s, $e)
        $p = New-Object Drawing.Pen $cLine, 1
        $e.Graphics.DrawRectangle($p, 0, 0, $s.Width - 1, $s.Height - 1)
        $p.Dispose()
    })
    return $b
}

$listWrap = New-Box 22 114 356 150
$rail.Controls.Add($listWrap)

$list = New-Object Windows.Forms.ListBox
$list.Location = New-Object Drawing.Point(2, 2)
$list.Size = New-Object Drawing.Size(350, 144)
$list.BackColor = $cField
$list.ForeColor = [Drawing.Color]::FromArgb(226, 212, 196)
$list.BorderStyle = 'None'
$list.SelectionMode = 'MultiExtended'
$list.AllowDrop = $true
$list.HorizontalScrollbar = $true
$list.Font = $script:Mono
$listWrap.Controls.Add($list)

$ph = New-Object Windows.Forms.Label
$ph.Text = "把 PNG / JPG 拖到这里`r`n（或直接拖文件夹）"
$ph.Location = New-Object Drawing.Point(0, 44)
$ph.Size = New-Object Drawing.Size(350, 52)
$ph.TextAlign = 'MiddleCenter'
$ph.ForeColor = [Drawing.Color]::FromArgb(96, 74, 54)
$ph.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9)
$ph.BackColor = $cField
$listWrap.Controls.Add($ph)
$ph.BringToFront()

function New-FlatButton([string]$text, [int]$x, [int]$y, [int]$w, [int]$h, [bool]$accent) {
    $b = New-Object Windows.Forms.Button
    $b.Text = $text
    $b.Location = New-Object Drawing.Point($x, $y)
    $b.Size = New-Object Drawing.Size($w, $h)
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 1
    $b.FlatAppearance.BorderColor = if ($accent) { $cAmberDp } else { $cLine }
    $b.BackColor = if ($accent) { $cRun } else { $cBtn }
    $b.ForeColor = if ($accent) { [Drawing.Color]::FromArgb(255, 240, 222) } else { $cText }
    $b.FlatAppearance.MouseOverBackColor = if ($accent) { $cRunOver } else { $cBtnOver }
    $b.FlatAppearance.MouseDownBackColor = if ($accent) { $cRun } else { $cField }
    $b.Font = if ($accent) { New-Object Drawing.Font('Microsoft YaHei UI', 10.5, [Drawing.FontStyle]::Bold) } else { $script:UIFont }
    $b.Cursor = 'Hand'
    $b.UseVisualStyleBackColor = $false
    return $b
}

$btnAddFile = New-FlatButton '添加图片' 22 272 112 26 $false
$btnAddFile.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8.5)
$rail.Controls.Add($btnAddFile)
$btnAddDir = New-FlatButton '添加文件夹' 142 272 112 26 $false
$btnAddDir.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8.5)
$rail.Controls.Add($btnAddDir)
$btnClear = New-FlatButton '清空' 262 272 116 26 $false
$btnClear.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8.5)
$rail.Controls.Add($btnClear)

# ---------------- 输出设置 ----------------
$grp = New-Object Windows.Forms.Panel
$grp.Location = New-Object Drawing.Point(22, 308)
$grp.Size = New-Object Drawing.Size(356, 116)
$grp.BackColor = $cPanelHi
$grp.add_Paint({
    param($s, $e)
    $p = New-Object Drawing.Pen $cLine, 1
    $e.Graphics.DrawRectangle($p, 0, 0, $s.Width - 1, $s.Height - 1)
    $p.Dispose()
    $f = New-Object Drawing.Font('Microsoft YaHei UI', 8)
    $br = New-Object Drawing.SolidBrush $cAmber
    $e.Graphics.DrawString('输出设置', $f, $br, 10, 3)
    $br.Dispose(); $f.Dispose()
})
$rail.Controls.Add($grp)

$lblOut = New-Object Windows.Forms.Label
$lblOut.Text = '目录'
$lblOut.Location = New-Object Drawing.Point(10, 24)
$lblOut.Size = New-Object Drawing.Size(32, 18)
$lblOut.ForeColor = $cText
$lblOut.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8.5)
$grp.Controls.Add($lblOut)

$outWrap = New-Box 44 21 238 24
$outWrap.BackColor = $cField
$grp.Controls.Add($outWrap)

$txtOut = New-Object Windows.Forms.TextBox
$txtOut.Location = New-Object Drawing.Point(4, 3)
$txtOut.Size = New-Object Drawing.Size(228, 18)
$txtOut.BackColor = $cField
$txtOut.ForeColor = $cText
$txtOut.BorderStyle = 'None'
$txtOut.Font = New-Object Drawing.Font('Segoe UI', 8.5)
$txtOut.Text = $script:OutDefault
$outWrap.Controls.Add($txtOut)

$btnOut = New-FlatButton '浏览' 288 20 58 26 $false
$btnOut.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8)
$grp.Controls.Add($btnOut)

$lblSize = New-Object Windows.Forms.Label
$lblSize.Text = '尺寸'
$lblSize.Location = New-Object Drawing.Point(10, 56)
$lblSize.Size = New-Object Drawing.Size(32, 18)
$lblSize.ForeColor = $cText
$lblSize.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8.5)
$grp.Controls.Add($lblSize)

$script:SizeOn = @{ '256' = $true; '128' = $true; '64' = $true; 'native' = $false; 'open' = $true }

function New-Toggle([string]$key, [string]$text, [int]$x, [int]$y, [int]$w) {
    $b = New-Object Windows.Forms.Button
    $b.Text = $text
    $b.Tag = $key
    $b.Location = New-Object Drawing.Point($x, $y)
    $b.Size = New-Object Drawing.Size($w, 24)
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 1
    $b.FlatAppearance.MouseOverBackColor = $cBtnOver
    $b.FlatAppearance.MouseDownBackColor = $cField
    $b.Font = New-Object Drawing.Font('Consolas', 8.5)
    $b.Cursor = 'Hand'
    $b.UseVisualStyleBackColor = $false
    $b.add_Click({
        param($s, $e)
        $script:SizeOn[$s.Tag] = -not $script:SizeOn[$s.Tag]
        Update-Toggles
    })
    return $b
}

$togButtons = @()
$togButtons += New-Toggle '256' '256' 44 52 48
$togButtons += New-Toggle '128' '128' 96 52 48
$togButtons += New-Toggle '64' '64' 148 52 48
$togButtons += New-Toggle 'native' '原尺寸' 200 52 58

function Update-Toggles {
    foreach ($b in $togButtons) {
        $on = [bool]$script:SizeOn[$b.Tag]
        if ($on) {
            $b.BackColor = $cOn
            $b.ForeColor = [Drawing.Color]::FromArgb(244, 200, 140)
            $b.FlatAppearance.BorderColor = $cAmberDp
        } else {
            $b.BackColor = $cBtn
            $b.ForeColor = $cDim
            $b.FlatAppearance.BorderColor = $cLine
        }
    }
}
foreach ($b in $togButtons) { $b.UseVisualStyleBackColor = $false; $grp.Controls.Add($b) }

$lblMode = New-Object Windows.Forms.Label
$lblMode.Text = '强度'
$lblMode.Location = New-Object Drawing.Point(10, 86)
$lblMode.Size = New-Object Drawing.Size(32, 18)
$lblMode.ForeColor = $cText
$lblMode.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8.5)
$grp.Controls.Add($lblMode)

$cmbMode = New-Object Windows.Forms.ComboBox
$cmbMode.DropDownStyle = 'DropDownList'
$cmbMode.FlatStyle = 'Flat'
$cmbMode.Location = New-Object Drawing.Point(44, 81)
$cmbMode.Size = New-Object Drawing.Size(112, 24)
$cmbMode.BackColor = $cField
$cmbMode.ForeColor = $cText
$cmbMode.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8.5)
[void]$cmbMode.Items.AddRange(@('自动（推荐）', '保守', '标准', '强力', '激进'))
$cmbMode.SelectedIndex = 0
$grp.Controls.Add($cmbMode)

$togOpen = New-Toggle 'open' '完成后打开文件夹' 166 81 180
$togOpen.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8.5)
$grp.Controls.Add($togOpen)
$togButtons += $togOpen

# ---------------- 进度条 ----------------
$bar = New-Object Windows.Forms.Panel
$bar.Location = New-Object Drawing.Point(22, 436)
$bar.Size = New-Object Drawing.Size(356, 10)
$bar.BackColor = $cPanelHi
$bar.add_Paint({
    param($s, $e)
    $p = New-Object Drawing.Pen $cLine, 1
    $e.Graphics.DrawRectangle($p, 0, 0, $s.Width - 1, $s.Height - 1)
    $p.Dispose()
    if ($script:barMax -gt 0 -and $script:barVal -gt 0) {
        $w = [int](($s.Width - 2) * [Math]::Min(1.0, $script:barVal / $script:barMax))
        if ($w -gt 0) {
            $br = New-Object Drawing.SolidBrush $cAmber
            $e.Graphics.FillRectangle($br, 1, 1, $w, $s.Height - 2)
            $br.Dispose()
        }
    }
})
$rail.Controls.Add($bar)

$logWrap = New-Box 22 454 356 92
$rail.Controls.Add($logWrap)

$log = New-Object Windows.Forms.TextBox
$log.Location = New-Object Drawing.Point(3, 3)
$log.Size = New-Object Drawing.Size(334, 84)
$log.Multiline = $true
$log.ReadOnly = $true
$log.ScrollBars = 'Vertical'
$log.BackColor = $cField
$log.ForeColor = [Drawing.Color]::FromArgb(196, 178, 158)
$log.BorderStyle = 'None'
$log.Font = $script:Mono
$logWrap.Controls.Add($log)

$btnRun = New-FlatButton '开始去背' 22 558 356 34 $true
$rail.Controls.Add($btnRun)
$btnOpenOut = New-FlatButton '打开输出文件夹' 22 600 168 28 $false
$btnOpenOut.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8.5)
$rail.Controls.Add($btnOpenOut)
$btnDoc = New-FlatButton '使用说明' 198 600 180 28 $false
$btnDoc.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8.5)
$rail.Controls.Add($btnDoc)

$lblStatus = New-Object Windows.Forms.Label
$lblStatus.Text = '就绪'
$lblStatus.Location = New-Object Drawing.Point(22, 748)
$lblStatus.Size = New-Object Drawing.Size(356, 20)
$lblStatus.TextAlign = 'MiddleRight'
$lblStatus.ForeColor = $cDim
$lblStatus.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8.5)
$rail.Controls.Add($lblStatus)

# ---------------- 背景选择 ----------------
$lblTheme = New-Object Windows.Forms.Label
$lblTheme.Text = '背景'
$lblTheme.Location = New-Object Drawing.Point(22, 638)
$lblTheme.Size = New-Object Drawing.Size(40, 18)
$lblTheme.ForeColor = $cDim
$lblTheme.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8.5)
$rail.Controls.Add($lblTheme)

$themeButtons = @{}
$tx = 22
foreach ($t in $script:Themes) {
    $k = $t.key
    $b = New-Object Windows.Forms.Button
    $b.Tag = $k
    $b.Location = New-Object Drawing.Point($tx, 660)
    $b.Size = New-Object Drawing.Size(82, 50)
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 2
    $b.FlatAppearance.BorderColor = $cLine
    $b.FlatAppearance.MouseOverBackColor = $cBtnOver
    $b.BackColor = $cField
    $b.UseVisualStyleBackColor = $false
    $b.Cursor = 'Hand'
    $thumb = Join-Path $script:ThemesDir ('thumb_' + $k + '.png')
    if (Test-Path $thumb) {
        $b.BackgroundImage = [Drawing.Image]::FromFile($thumb)
        $b.BackgroundImageLayout = 'Stretch'
    }
    $b.add_Click({ param($s, $e) Set-Theme $s.Tag })
    $rail.Controls.Add($b)
    $themeButtons[$k] = $b

    $lb = New-Object Windows.Forms.Label
    $lb.Text = $t.name
    $lb.Location = New-Object Drawing.Point($tx, 712)
    $lb.Size = New-Object Drawing.Size(82, 16)
    $lb.TextAlign = 'MiddleCenter'
    $lb.ForeColor = $cDim
    $lb.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8)
    $rail.Controls.Add($lb)
    $tx += 88
}

# ---------------- 逻辑 ----------------
function Set-Theme([string]$key) {
    $path = Join-Path $script:ThemesDir ($key + '_bg.png')
    if (-not (Test-Path $path)) { return }
    $form.BackgroundImage = $null
    if ($script:bgImg) { $script:bgImg.Dispose(); $script:bgImg = $null }
    $script:bgImg = [Drawing.Image]::FromFile($path)
    $form.BackgroundImage = $script:bgImg
    $form.BackgroundImageLayout = 'Stretch'
    $script:themeKey = $key
    foreach ($k in $themeButtons.Keys) {
        $btn = $themeButtons[$k]
        if ($k -eq $key) { $btn.FlatAppearance.BorderColor = $cAmber }
        else { $btn.FlatAppearance.BorderColor = $cLine }
    }
    Save-Cfg
}

function Save-Cfg {
    try {
        @{ out = $txtOut.Text; theme = $script:themeKey; py = $script:Py } |
            ConvertTo-Json -Compress | Set-Content -LiteralPath $script:CfgFile -Encoding UTF8
    } catch { }
}

function Add-Log([string]$s) {
    $log.AppendText($s + "`r`n")
    $log.SelectionStart = $log.TextLength
    $log.ScrollToCaret()
    [Windows.Forms.Application]::DoEvents()
}

function Set-Bar([int]$val, [int]$max) {
    $script:barMax = [Math]::Max(1, $max)
    $script:barVal = $val
    $bar.Invalidate()
    [Windows.Forms.Application]::DoEvents()
}

function Add-Paths($paths) {
    $n0 = $list.Items.Count
    foreach ($p in $paths) {
        if ([string]::IsNullOrWhiteSpace($p)) { continue }
        if (Test-Path -LiteralPath $p -PathType Container) {
            Get-ChildItem -LiteralPath $p -File -ErrorAction SilentlyContinue |
                Where-Object { $script:ImgExt -contains $_.Extension.ToLower() } |
                ForEach-Object { if (-not $list.Items.Contains($_.FullName)) { [void]$list.Items.Add($_.FullName) } }
        }
        elseif (Test-Path -LiteralPath $p -PathType Leaf) {
            $ext = [IO.Path]::GetExtension($p).ToLower()
            if ($script:ImgExt -contains $ext -and -not $list.Items.Contains($p)) { [void]$list.Items.Add($p) }
        }
    }
    $add = $list.Items.Count - $n0
    if ($add -gt 0) { Add-Log ("加入 $add 张") }
    $lblStatus.Text = "列表里 $($list.Items.Count) 张"
    $ph.Visible = ($list.Items.Count -eq 0)
}

$script:onDragEnter = {
    param($s, $e)
    if ($e.Data.GetDataPresent([Windows.Forms.DataFormats]::FileDrop)) { $e.Effect = 'Copy' } else { $e.Effect = 'None' }
}
$script:onDragDrop = {
    param($s, $e)
    if ($e.Data.GetDataPresent([Windows.Forms.DataFormats]::FileDrop)) {
        Add-Paths ($e.Data.GetData([Windows.Forms.DataFormats]::FileDrop))
    }
}
foreach ($c in @($form, $rail, $listWrap, $list, $grp, $logWrap, $log, $bar, $lblHint)) {
    $c.AllowDrop = $true
    $c.add_DragEnter($script:onDragEnter)
    $c.add_DragDrop($script:onDragDrop)
}

$btnAddFile.add_Click({
    $dlg = New-Object Windows.Forms.OpenFileDialog
    $dlg.Multiselect = $true
    $dlg.Filter = '图片|*.png;*.jpg;*.jpeg;*.webp;*.bmp|所有文件|*.*'
    if ($dlg.ShowDialog() -eq 'OK') { Add-Paths $dlg.FileNames }
})

$btnAddDir.add_Click({
    $dlg = New-Object Windows.Forms.FolderBrowserDialog
    if ($dlg.ShowDialog() -eq 'OK') { Add-Paths @($dlg.SelectedPath) }
})

$btnClear.add_Click({
    if ($script:Running) { return }
    $list.Items.Clear()
    Set-Bar 0 1
    $lblStatus.Text = '就绪'
    $ph.Visible = $true
})

$btnOut.add_Click({
    $dlg = New-Object Windows.Forms.FolderBrowserDialog
    if (Test-Path -LiteralPath $txtOut.Text) { $dlg.SelectedPath = $txtOut.Text }
    if ($dlg.ShowDialog() -eq 'OK') { $txtOut.Text = $dlg.SelectedPath; Save-Cfg }
})

$btnOpenOut.add_Click({
    $d = $txtOut.Text
    if (Test-Path -LiteralPath $d) { Start-Process explorer.exe $d }
    else { [void][Windows.Forms.MessageBox]::Show('输出目录还不存在，先跑一次吧。', '像素去背') }
})

$btnDoc.add_Click({
    $doc = Join-Path $script:Root '使用说明.txt'
    if (Test-Path $doc) { Start-Process notepad.exe $doc }
})

$btnRun.add_Click({
    if ($script:Running) { return }
    if ($list.Items.Count -eq 0) {
        [void][Windows.Forms.MessageBox]::Show('先把图片拖进来吧。', '像素去背')
        return
    }
    $sizes = @()
    if ($script:SizeOn['256']) { $sizes += '256' }
    if ($script:SizeOn['128']) { $sizes += '128' }
    if ($script:SizeOn['64']) { $sizes += '64' }
    if ($sizes.Count -eq 0 -and -not $script:SizeOn['native']) {
        [void][Windows.Forms.MessageBox]::Show('至少选一个输出尺寸。', '像素去背')
        return
    }
    $modeMap = @{ '自动（推荐）' = 'auto'; '保守' = 'conservative'; '标准' = 'standard'; '强力' = 'strong'; '激进' = 'aggressive' }
    $mode = $modeMap[$cmbMode.SelectedItem.ToString()]
    $out = $txtOut.Text.Trim()
    if ([string]::IsNullOrWhiteSpace($out)) { [void][Windows.Forms.MessageBox]::Show('输出目录不能为空。', '像素去背'); return }
    try { [void][IO.Directory]::CreateDirectory($out) } catch { [void][Windows.Forms.MessageBox]::Show("建不了输出目录：$out", '像素去背'); return }
    Save-Cfg

    $script:Running = $true
    $btnRun.Enabled = $false
    $btnRun.Text = '处理中…'
    $log.Clear()
    $n = $list.Items.Count
    Set-Bar 0 $n
    $sw = [Diagnostics.Stopwatch]::StartNew()
    Add-Log ("开始：$n 张")

    $argList = @($script:Cli, '--out', $out, '--mode', $mode)
    if ($sizes.Count -gt 0) { $argList += @('--sizes', ($sizes -join ',')) }
    if ($script:SizeOn['native']) { $argList += '--native' }
    foreach ($it in $list.Items) { $argList += $it }

    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $script:Py
    $psi.Arguments = ($argList | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } }) -join ' '
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.WorkingDirectory = $script:Root

    $fail = 0
    try {
        $proc = [Diagnostics.Process]::Start($psi)
        while ($true) {
            $line = $proc.StandardOutput.ReadLine()
            if ($null -eq $line) { break }
            if ($line -like 'PROG *') {
                $pz = $line.Split(' ')
                Set-Bar ([int]$pz[1] - 1) ([int]$pz[2])
                $lblStatus.Text = "处理中 $($pz[1])/$($pz[2])"
            }
            elseif ($line -like 'OK *') {
                $pz = $line.Split(' ')
                Set-Bar ([int]$pz[1]) $script:barMax
                Add-Log ("  [OK]   #{0}  {1}  ({2})" -f $pz[1], $pz[2], $pz[3])
            }
            elseif ($line -like 'ERR *') {
                $fail++
                Add-Log ("  [失败] " + $line)
            }
            elseif ($line -like 'DONE *') {
                Add-Log '全部完成。'
            }
            [Windows.Forms.Application]::DoEvents()
        }
        $err = $proc.StandardError.ReadToEnd()
        $proc.WaitForExit()
        if ($err -and $err.Trim().Length -gt 0) { Add-Log ('[stderr] ' + $err.Trim()) }
    }
    catch {
        Add-Log ('启动失败：' + $_.Exception.Message)
        $fail++
    }

    $sw.Stop()
    Set-Bar $script:barMax $script:barMax
    $sec = [Math]::Round($sw.Elapsed.TotalSeconds, 1)
    if ($fail -eq 0) { $lblStatus.Text = "完成 · 用时 $sec s" }
    else { $lblStatus.Text = "完成（$fail 张失败）· 用时 $sec s" }
    Add-Log "--- 用时 $sec s   报告：_去背报告.json"
    $script:Running = $false
    $btnRun.Enabled = $true
    $btnRun.Text = '开始去背'
    if ($script:SizeOn['open']) { Start-Process explorer.exe $out }
})

$form.add_FormClosing({
    param($s, $e)
    if ($script:Running) {
        $r = [Windows.Forms.MessageBox]::Show('还在处理中，确定要关掉吗？', '像素去背', 'YesNo', 'Warning')
        if ($r -ne 'Yes') { $e.Cancel = $true }
    }
})

# 启动：读配置 → 上主题
if (Test-Path $script:CfgFile) {
    try {
        $cfg = Get-Content -LiteralPath $script:CfgFile -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($cfg.out) { $txtOut.Text = $cfg.out }
        if ($cfg.theme) { $script:themeKey = $cfg.theme }
        $p2 = Resolve-Python $cfg.py
        if ($p2) { $script:Py = $p2 }
    } catch { }
}
Update-Toggles
Set-Theme $script:themeKey
Add-Log '准备就绪：拖图进来，点「开始去背」导出透明 PNG'
# 以隐藏窗口方式启动时（wscript 的 style 0），WinForms 第一次 Show 会被系统吞掉，这里强制显示
if (-not ('PMWin32' -as [type])) {
    Add-Type -Namespace '' -Name 'PMWin32' -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool ShowWindow(System.IntPtr h, int c);
[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern bool SetForegroundWindow(System.IntPtr h);
'@
}
$script:showTimer = New-Object Windows.Forms.Timer
$script:showTimer.Interval = 120
$script:showTimer.Add_Tick({
    if ($form.IsHandleCreated) {
        [void][PMWin32]::ShowWindow($form.Handle, 5)
        [void][PMWin32]::ShowWindow($form.Handle, 5)
        [void][PMWin32]::SetForegroundWindow($form.Handle)
        $script:showTimer.Stop()
        $script:showTimer.Dispose()
    }
})
$script:showTimer.Start()

[void]$form.ShowDialog()
