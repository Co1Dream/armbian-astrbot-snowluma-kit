Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Net.Http
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# Win32 前台进程与空闲时长探针（0-Token，本地隐私过滤）
if (-not ("PetWinProbe" -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;

public static class PetWinProbe {
    [StructLayout(LayoutKind.Sequential)]
    private struct LASTINPUTINFO {
        public uint cbSize;
        public uint dwTime;
    }

    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetWindowText(IntPtr hWnd, StringBuilder lpString, int nMaxCount);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint lpdwProcessId);

    [DllImport("user32.dll")]
    private static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);

    public static string GetActiveProcessName() {
        try {
            IntPtr hWnd = GetForegroundWindow();
            if (hWnd == IntPtr.Zero) return "";
            uint pid = 0;
            GetWindowThreadProcessId(hWnd, out pid);
            if (pid == 0) return "";
            using (Process p = Process.GetProcessById((int)pid)) {
                return p.ProcessName ?? "";
            }
        } catch {
            return "";
        }
    }

    public static string GetActiveWindowTitle() {
        try {
            IntPtr hWnd = GetForegroundWindow();
            if (hWnd == IntPtr.Zero) return "";
            StringBuilder sb = new StringBuilder(256);
            int len = GetWindowText(hWnd, sb, sb.Capacity);
            return len > 0 ? sb.ToString() : "";
        } catch {
            return "";
        }
    }

    public static int GetIdleSeconds() {
        try {
            LASTINPUTINFO info = new LASTINPUTINFO();
            info.cbSize = (uint)Marshal.SizeOf(info);
            if (!GetLastInputInfo(ref info)) return 0;
            uint now = unchecked((uint)Environment.TickCount);
            uint diff = unchecked(now - info.dwTime);
            return (int)(diff / 1000u);
        } catch {
            return 0;
        }
    }
}
"@ -Language CSharp
}

# Win32 激光笔红点 & 桌宠防误触点击穿透助手
if (-not ("PetWinOverlay" -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;

public static class PetWinOverlay {
    private const int GWL_EXSTYLE = -20;
    private const int WS_EX_TRANSPARENT = 0x00000020;
    private const int WS_EX_TOOLWINDOW  = 0x00000080;
    private const int WS_EX_NOACTIVATE  = 0x08000000;

    [DllImport("user32.dll")]
    private static extern int GetWindowLong(IntPtr hWnd, int nIndex);

    [DllImport("user32.dll")]
    private static extern int SetWindowLong(IntPtr hWnd, int nIndex, int dwNewLong);

    public static void MakeClickThrough(IntPtr hWnd) {
        if (hWnd == IntPtr.Zero) return;
        int ex = GetWindowLong(hWnd, GWL_EXSTYLE);
        SetWindowLong(hWnd, GWL_EXSTYLE, ex | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE);
    }

    public static void SetClickThrough(IntPtr hWnd, bool enable) {
        if (hWnd == IntPtr.Zero) return;
        int ex = GetWindowLong(hWnd, GWL_EXSTYLE);
        if (enable) {
            SetWindowLong(hWnd, GWL_EXSTYLE, ex | WS_EX_TRANSPARENT | WS_EX_NOACTIVATE);
        } else {
            SetWindowLong(hWnd, GWL_EXSTYLE, ex & ~WS_EX_TRANSPARENT & ~WS_EX_NOACTIVATE);
        }
    }
}
"@ -Language CSharp
}

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$AssetsDir = Join-Path $ScriptDir "assets"
$ApiBase   = "http://192.168.0.100:8099"
$ApiToken  = ""  # 若后台 _conf_schema.json 填了 api_token，这里填同一个值
$TabletSSH = "root@192.168.0.100"
$WebUiUrl  = "http://192.168.0.100:6185"
$NapCatUrl = "http://192.168.0.100:5099"

$PrivacyTitleKeywords = @(
    "无痕", "隐私", "InPrivate", "Incognito",
    "密码", "Password", "KeePass", "Bitwarden", "1Password",
    "银行", "网银", "支付宝", "微信支付", "付款", "支付"
)

$FeedImageExts = @(".jpg", ".jpeg", ".png", ".webp", ".gif")
$FeedAudioExts = @(".mp3", ".wav", ".ogg", ".m4a", ".flac")
$FeedMaxBytes  = 10 * 1024 * 1024

$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="XiaoshandianPet"
        Width="336" Height="694"
        WindowStyle="None"
        AllowsTransparency="True"
        Background="Transparent"
        Topmost="True"
        ShowInTaskbar="False"
        ResizeMode="NoResize">
    <Window.Resources>
        <Style x:Key="SoftBtn" TargetType="Button">
            <Setter Property="Background" Value="#F1F5F9"/>
            <Setter Property="Foreground" Value="#334155"/>
            <Setter Property="BorderBrush" Value="#E2E8F0"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="FontFamily" Value="Microsoft YaHei UI"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="10,7"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="10" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#E2E8F0"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="PrimaryBtn" TargetType="Button">
            <Setter Property="Foreground" Value="#FFFFFF"/>
            <Setter Property="FontFamily" Value="Microsoft YaHei UI"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="FontWeight" Value="Bold"/>
            <Setter Property="Padding" Value="12,7"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" CornerRadius="10" Padding="{TemplateBinding Padding}">
                            <Border.Background>
                                <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                    <GradientStop Color="#7C3AED" Offset="0"/>
                                    <GradientStop Color="#3B82F6" Offset="1"/>
                                </LinearGradientBrush>
                            </Border.Background>
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Opacity" Value="0.9"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="GiftBtn" TargetType="Button">
            <Setter Property="Foreground" Value="#FFFFFF"/>
            <Setter Property="FontFamily" Value="Microsoft YaHei UI"/>
            <Setter Property="FontSize" Value="11.5"/>
            <Setter Property="FontWeight" Value="Bold"/>
            <Setter Property="Padding" Value="10,5"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" CornerRadius="14" Padding="{TemplateBinding Padding}"
                                BorderBrush="#FDE68A" BorderThickness="1.2">
                            <Border.Background>
                                <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                    <GradientStop Color="#F59E0B" Offset="0"/>
                                    <GradientStop Color="#EC4899" Offset="1"/>
                                </LinearGradientBrush>
                            </Border.Background>
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Opacity" Value="0.92"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="*"/>
            <RowDefinition Height="212"/>
        </Grid.RowDefinitions>

        <!-- Cockpit Dashboard Card -->
        <Border x:Name="CockpitCard" Grid.Row="0"
                VerticalAlignment="Bottom" HorizontalAlignment="Center"
                Width="312" Margin="0,0,0,6" Padding="14,12"
                CornerRadius="18"
                Background="#F7FAFCFF"
                BorderBrush="#DDD6FE" BorderThickness="1.2"
                Visibility="Collapsed">
            <Border.Effect>
                <DropShadowEffect Color="#4C1D95" BlurRadius="18" ShadowDepth="4" Opacity="0.16"/>
            </Border.Effect>
            <StackPanel>
                <Grid Margin="0,0,0,8">
                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                        <TextBlock Text="✦ 小闪电" FontFamily="Microsoft YaHei UI" FontSize="14" FontWeight="Bold" Foreground="#0F172A" VerticalAlignment="Center"/>
                        <Border x:Name="StatusBadge" Background="#EDE9FE" BorderBrush="#C4B5FD" BorderThickness="1" CornerRadius="10" Padding="8,2" Margin="8,0,0,0" VerticalAlignment="Center">
                            <TextBlock x:Name="StatusText" Text="在线中" FontFamily="Microsoft YaHei UI" FontSize="11" FontWeight="SemiBold" Foreground="#6D28D9"/>
                        </Border>
                    </StackPanel>
                    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
                        <TextBlock x:Name="PokeCountText" Text="已被戳 0 次" FontFamily="Microsoft YaHei UI" FontSize="11" Foreground="#94A3B8" VerticalAlignment="Center" Margin="0,0,8,0"/>
                        <Button x:Name="BtnCloseCard" Content="×" Width="24" Height="24" Padding="0" Style="{StaticResource SoftBtn}"/>
                    </StackPanel>
                </Grid>

                <Border Background="#F5F3FF" BorderBrush="#DDD6FE" BorderThickness="1" CornerRadius="10" Padding="10,7" Margin="0,0,0,9">
                    <StackPanel>
                        <TextBlock x:Name="AffectionValText" Text="💖 好感 0 · 新室友" FontFamily="Microsoft YaHei UI" FontSize="11.5" FontWeight="Bold" Foreground="#7C3AED" TextTrimming="CharacterEllipsis"/>
                        <TextBlock x:Name="FeelingBadgeText" Text="⚡ 黑豹 X2 原生永动机" FontFamily="Microsoft YaHei UI" FontSize="11" FontWeight="SemiBold" Foreground="#059669" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                        <TextBlock x:Name="PcWatchText" Text="💻 PC 伴侣：等待上报..." FontFamily="Microsoft YaHei UI" FontSize="11" Foreground="#475569" Margin="0,3,0,0" TextTrimming="CharacterEllipsis"/>
                        <TextBlock x:Name="OutingInfoText" Text="🐾 动向：宅在黑豹 X2 里待机" FontFamily="Microsoft YaHei UI" FontSize="11" Foreground="#64748B" Margin="0,2,0,0" TextTrimming="CharacterEllipsis"/>
                    </StackPanel>
                </Border>

                <Grid Margin="0,0,0,8">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="8"/>
                        <ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>
                    <Border x:Name="QqCard" Grid.Column="0" Background="#F1F5F9" BorderBrush="#E2E8F0" BorderThickness="1" CornerRadius="10" Padding="10,7" Cursor="Hand" ToolTip="点击打开 SnowLuma WebUI">
                        <StackPanel>
                            <TextBlock Text="📡 QQ 状态" FontFamily="Microsoft YaHei UI" FontSize="11" Foreground="#64748B"/>
                            <StackPanel Orientation="Horizontal" Margin="0,2,0,0" VerticalAlignment="Center">
                                <Ellipse x:Name="QqDot" Width="8" Height="8" Fill="#10B981" VerticalAlignment="Center" Margin="0,1,6,0"/>
                                <TextBlock x:Name="QqValText" Text="检测中..." FontFamily="Microsoft YaHei UI" FontSize="13.5" FontWeight="Bold" Foreground="#059669"/>
                            </StackPanel>
                        </StackPanel>
                    </Border>
                    <Border Grid.Column="2" Background="#F1F5F9" BorderBrush="#E2E8F0" BorderThickness="1" CornerRadius="10" Padding="10,7">
                        <StackPanel>
                            <TextBlock Text="🌡️ 主机温度" FontFamily="Microsoft YaHei UI" FontSize="11" Foreground="#64748B"/>
                            <TextBlock x:Name="BatValText" Text="--°C" FontFamily="Microsoft YaHei UI" FontSize="13.5" FontWeight="Bold" Foreground="#059669" Margin="0,2,0,0"/>
                        </StackPanel>
                    </Border>
                </Grid>

                <Grid Margin="0,0,0,8">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="8"/>
                        <ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>
                    <Border Grid.Column="0" Background="#F1F5F9" BorderBrush="#E2E8F0" BorderThickness="1" CornerRadius="10" Padding="10,7">
                        <StackPanel>
                            <TextBlock Text="📊 累计 Token" FontFamily="Microsoft YaHei UI" FontSize="11" Foreground="#64748B"/>
                            <TextBlock x:Name="TokenValText" Text="读取中..." FontFamily="Microsoft YaHei UI" FontSize="13.5" FontWeight="Bold" Foreground="#0F172A" Margin="0,2,0,0"/>
                        </StackPanel>
                    </Border>
                    <Border Grid.Column="2" Background="#F1F5F9" BorderBrush="#E2E8F0" BorderThickness="1" CornerRadius="10" Padding="10,7">
                        <StackPanel>
                            <TextBlock Text="⚡ 主机 CPU 负载" FontFamily="Microsoft YaHei UI" FontSize="11" Foreground="#64748B"/>
                            <TextBlock x:Name="CpuValText" Text="--" FontFamily="Microsoft YaHei UI" FontSize="13.5" FontWeight="Bold" Foreground="#0284C7" Margin="0,2,0,0"/>
                        </StackPanel>
                    </Border>
                </Grid>

                <Grid Margin="0,0,0,3">
                    <TextBlock Text="🧠 内存占用" FontFamily="Microsoft YaHei UI" FontSize="12" FontWeight="SemiBold" Foreground="#334155"/>
                    <TextBlock x:Name="MemValText" Text="-- / --" HorizontalAlignment="Right" FontFamily="Microsoft YaHei UI" FontSize="11.5" FontWeight="Bold" Foreground="#059669"/>
                </Grid>
                <Grid Height="7" Margin="0,0,0,7">
                    <Border Background="#E2E8F0" CornerRadius="3.5"/>
                    <Border x:Name="MemBar" Background="#10B981" CornerRadius="3.5" HorizontalAlignment="Left" Width="10"/>
                </Grid>

                <Grid Margin="0,0,0,3">
                    <TextBlock Text="💾 存储空间" FontFamily="Microsoft YaHei UI" FontSize="12" FontWeight="SemiBold" Foreground="#334155"/>
                    <TextBlock x:Name="DiskValText" Text="-- / --" HorizontalAlignment="Right" FontFamily="Microsoft YaHei UI" FontSize="11.5" FontWeight="Bold" Foreground="#059669"/>
                </Grid>
                <Grid Height="7" Margin="0,0,0,10">
                    <Border Background="#E2E8F0" CornerRadius="3.5"/>
                    <Border x:Name="DiskBar" Background="#10B981" CornerRadius="3.5" HorizontalAlignment="Left" Width="10"/>
                </Grid>

                <Grid Margin="0,0,0,6">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="1.15*"/>
                        <ColumnDefinition Width="6"/>
                        <ColumnDefinition Width="1.15*"/>
                    </Grid.ColumnDefinitions>
                    <Button x:Name="BtnFeedFish" Grid.Column="0" Content="🐟 投喂小鱼干" Style="{StaticResource GiftBtn}"/>
                    <Button x:Name="BtnBag" Grid.Column="2" Content="🎒 背包 / 图鉴" Style="{StaticResource SoftBtn}"/>
                </Grid>

                <Grid Margin="0,0,0,6">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="1.15*"/>
                        <ColumnDefinition Width="6"/>
                        <ColumnDefinition Width="1.15*"/>
                    </Grid.ColumnDefinitions>
                    <Button x:Name="BtnLifeAction" Grid.Column="0" Content="🎒 放风出门" Style="{StaticResource SoftBtn}"/>
                    <Button x:Name="BtnLaser" Grid.Column="2" Content="🔴 掏激光笔" Style="{StaticResource SoftBtn}"/>
                </Grid>

                <Button x:Name="BtnLookScreen" Margin="0,0,0,6" Style="{StaticResource SoftBtn}" ToolTip="点击让小闪电偷看一眼当前屏幕并吐槽（默认绝不后台截屏）">
                    <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center">
                        <Image x:Name="PeekIconImg" Width="22" Height="22" Margin="0,0,6,0" RenderOptions.BitmapScalingMode="HighQuality"/>
                        <TextBlock Text="给小闪电看一眼屏幕" VerticalAlignment="Center" FontWeight="SemiBold"/>
                    </StackPanel>
                </Button>

                <Grid>
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="1.25*"/>
                        <ColumnDefinition Width="6"/>
                        <ColumnDefinition Width="0.9*"/>
                        <ColumnDefinition Width="6"/>
                        <ColumnDefinition Width="0.9*"/>
                    </Grid.ColumnDefinitions>
                    <Button x:Name="BtnOpenWeb" Grid.Column="0" Content="🌐 AstrBot" Style="{StaticResource PrimaryBtn}"/>
                    <Button x:Name="BtnRefresh" Grid.Column="2" Content="🔄 刷新" Style="{StaticResource SoftBtn}"/>
                    <Button x:Name="BtnHideCard" Grid.Column="4" Content="✨ 收起" Style="{StaticResource SoftBtn}"/>
                </Grid>
            </StackPanel>
        </Border>

        <!-- Speech Bubble -->
        <Border x:Name="BubbleBox" Grid.Row="0"
                VerticalAlignment="Bottom" HorizontalAlignment="Center"
                Margin="10,0,10,4" Padding="10,6"
                CornerRadius="14"
                Background="#F5FFFFFF"
                BorderBrush="#C084FC" BorderThickness="1.5"
                Visibility="Collapsed"
                MaxWidth="264">
            <Border.Effect>
                <DropShadowEffect Color="#6B21A8" BlurRadius="10" ShadowDepth="2" Opacity="0.22"/>
            </Border.Effect>
            <TextBlock x:Name="BubbleText"
                       Text=""
                       FontFamily="Microsoft YaHei UI"
                       FontSize="12"
                       Foreground="#3B0764"
                       TextWrapping="Wrap"
                       TextAlignment="Center"/>
        </Border>

        <!-- Pet Drop Zone + Image + Floating Badges -->
        <Grid x:Name="PetDropZone" Grid.Row="1"
              HorizontalAlignment="Center" VerticalAlignment="Bottom"
              Width="236" Height="208"
              Background="Transparent"
              AllowDrop="True">

            <Border x:Name="DropHalo"
                    Width="198" Height="198"
                    CornerRadius="99"
                    BorderBrush="#F472B6" BorderThickness="3"
                    Background="#28FCE7F3"
                    HorizontalAlignment="Center" VerticalAlignment="Bottom"
                    Visibility="Collapsed"
                    IsHitTestVisible="False"/>

            <Image x:Name="PetImage"
                   Width="190" Height="190"
                   Stretch="Uniform"
                   HorizontalAlignment="Center"
                   VerticalAlignment="Bottom"
                   RenderTransformOrigin="0.5,1.0"
                   Cursor="Hand">
                <Image.RenderTransform>
                    <TransformGroup>
                        <ScaleTransform x:Name="PetScale" ScaleX="1" ScaleY="1"/>
                        <RotateTransform x:Name="PetRotate" Angle="0"/>
                    </TransformGroup>
                </Image.RenderTransform>
            </Image>

            <Border x:Name="DropHintBadge"
                    Background="#E6EC4899"
                    CornerRadius="12" Padding="10,4"
                    HorizontalAlignment="Center" VerticalAlignment="Top"
                    Margin="0,2,0,0"
                    Visibility="Collapsed"
                    IsHitTestVisible="False">
                <TextBlock x:Name="DropHintText"
                           Text="🍖 啊呜！松手喂我喵~"
                           FontFamily="Microsoft YaHei UI"
                           FontSize="11.5" FontWeight="Bold"
                           Foreground="#FFFFFF"/>
            </Border>

            <Button x:Name="GiftBadge"
                    Content="🎁 拆礼物!"
                    Style="{StaticResource GiftBtn}"
                    HorizontalAlignment="Right"
                    VerticalAlignment="Top"
                    Margin="0,8,4,0"
                    Visibility="Collapsed">
                <Button.RenderTransform>
                    <TranslateTransform x:Name="GiftY" Y="0"/>
                </Button.RenderTransform>
            </Button>

            <TextBlock x:Name="MilestoneBadge"
                       Text=""
                       FontSize="22"
                       HorizontalAlignment="Center"
                       VerticalAlignment="Top"
                       Margin="0,0,0,0"
                       Visibility="Collapsed"
                       IsHitTestVisible="False">
                <TextBlock.Effect>
                    <DropShadowEffect Color="#F59E0B" BlurRadius="8" ShadowDepth="0" Opacity="0.7"/>
                </TextBlock.Effect>
            </TextBlock>

            <TextBlock x:Name="HeartPop"
                       Text="♥"
                       FontSize="24"
                       Foreground="#F472B6"
                       HorizontalAlignment="Center"
                       VerticalAlignment="Top"
                       Margin="0,4,0,0"
                       Opacity="0"
                       IsHitTestVisible="False">
                <TextBlock.RenderTransform>
                    <TranslateTransform x:Name="HeartY" Y="0"/>
                </TextBlock.RenderTransform>
            </TextBlock>
        </Grid>
    </Grid>
</Window>
"@

$laserXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="XiaoshandianLaser"
        Width="26" Height="26"
        WindowStyle="None"
        AllowsTransparency="True"
        Background="Transparent"
        Topmost="True"
        ShowInTaskbar="False"
        ShowActivated="False"
        IsHitTestVisible="False"
        Focusable="False"
        ResizeMode="NoResize">
    <Grid IsHitTestVisible="False">
        <Ellipse Width="22" Height="22" HorizontalAlignment="Center" VerticalAlignment="Center">
            <Ellipse.Fill>
                <RadialGradientBrush>
                    <GradientStop Color="#FFFFFFFF" Offset="0.0"/>
                    <GradientStop Color="#FFFF1E42" Offset="0.32"/>
                    <GradientStop Color="#99FF0033" Offset="0.62"/>
                    <GradientStop Color="#00FF0033" Offset="1.0"/>
                </RadialGradientBrush>
            </Ellipse.Fill>
        </Ellipse>
    </Grid>
</Window>
"@


$bagXaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="小闪电的背包与图鉴"
        Width="404" Height="536"
        WindowStyle="None"
        AllowsTransparency="True"
        Background="Transparent"
        Topmost="True"
        ShowInTaskbar="False"
        ResizeMode="NoResize">
    <Window.Resources>
        <Style x:Key="BagSoftBtn" TargetType="Button">
            <Setter Property="Background" Value="#F1F5F9"/>
            <Setter Property="Foreground" Value="#334155"/>
            <Setter Property="BorderBrush" Value="#E2E8F0"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="FontFamily" Value="Microsoft YaHei UI"/>
            <Setter Property="FontSize" Value="11.5"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="10,5"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="9" Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="#E2E8F0"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="TabActiveBtn" TargetType="Button">
            <Setter Property="Foreground" Value="#FFFFFF"/>
            <Setter Property="FontFamily" Value="Microsoft YaHei UI"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="FontWeight" Value="Bold"/>
            <Setter Property="Padding" Value="12,7"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd" CornerRadius="10" Padding="{TemplateBinding Padding}">
                            <Border.Background>
                                <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                                    <GradientStop Color="#7C3AED" Offset="0"/>
                                    <GradientStop Color="#EC4899" Offset="1"/>
                                </LinearGradientBrush>
                            </Border.Background>
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Border Margin="10" CornerRadius="18" Background="#FAFCFF" BorderBrush="#DDD6FE" BorderThickness="1.5">
        <Border.Effect>
            <DropShadowEffect Color="#4C1D95" BlurRadius="16" ShadowDepth="4" Opacity="0.22"/>
        </Border.Effect>
        <Grid Margin="14,12">
            <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
                <RowDefinition Height="Auto"/>
            </Grid.RowDefinitions>

            <Grid x:Name="BagHeader" Grid.Row="0" Margin="0,0,0,10" Background="Transparent" Cursor="SizeAll">
                <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
                    <TextBlock Text="🎒 小闪电的百宝箱" FontFamily="Microsoft YaHei UI" FontSize="14.5" FontWeight="Bold" Foreground="#0F172A" VerticalAlignment="Center"/>
                    <Border Background="#EDE9FE" BorderBrush="#C4B5FD" BorderThickness="1" CornerRadius="10" Padding="8,2" Margin="8,0,0,0" VerticalAlignment="Center">
                        <TextBlock x:Name="BagProgressBadge" Text="图鉴 0 / 28" FontFamily="Microsoft YaHei UI" FontSize="11" FontWeight="Bold" Foreground="#6D28D9"/>
                    </Border>
                </StackPanel>
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
                    <Button x:Name="BtnBagRefresh" Content="🔄" Width="28" Height="26" Padding="0" Margin="0,0,6,0" Style="{StaticResource BagSoftBtn}"/>
                    <Button x:Name="BtnBagClose" Content="×" Width="28" Height="26" Padding="0" Style="{StaticResource BagSoftBtn}"/>
                </StackPanel>
            </Grid>

            <Grid Grid.Row="1" Margin="0,0,0,10">
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="8"/>
                    <ColumnDefinition Width="*"/>
                </Grid.ColumnDefinitions>
                <Button x:Name="BtnTabBag" Grid.Column="0" Content="🎒 背包道具" Style="{StaticResource TabActiveBtn}"/>
                <Button x:Name="BtnTabCodex" Grid.Column="2" Content="📖 拾荒图鉴" Style="{StaticResource BagSoftBtn}"/>
            </Grid>

            <!-- Tab 1: Bag -->
            <ScrollViewer x:Name="BagScroll" Grid.Row="2" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                <StackPanel x:Name="BagListPanel" Margin="0,0,4,0"/>
            </ScrollViewer>

            <!-- Tab 2: Codex -->
            <Grid x:Name="CodexPanel" Grid.Row="2" Visibility="Collapsed">
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>
                <Border Grid.Row="0" Background="#F5F3FF" BorderBrush="#DDD6FE" BorderThickness="1" CornerRadius="10" Padding="10,7" Margin="0,0,0,8">
                    <StackPanel>
                        <Grid Margin="0,0,0,4">
                            <TextBlock Text="📖 拾荒收集总进度" FontFamily="Microsoft YaHei UI" FontSize="11.5" FontWeight="Bold" Foreground="#5B21B6"/>
                            <TextBlock x:Name="CodexProgressText" Text="0 / 28 (0%)" HorizontalAlignment="Right" FontFamily="Microsoft YaHei UI" FontSize="11.5" FontWeight="Bold" Foreground="#7C3AED"/>
                        </Grid>
                        <Grid Height="7">
                            <Border Background="#E2E8F0" CornerRadius="3.5"/>
                            <Border x:Name="CodexProgressBar" Background="#8B5CF6" CornerRadius="3.5" HorizontalAlignment="Left" Width="6"/>
                        </Grid>
                    </StackPanel>
                </Border>
                <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                    <StackPanel x:Name="CodexListPanel" Margin="0,0,4,0"/>
                </ScrollViewer>
            </Grid>

            <TextBlock x:Name="BagStatusFooter" Grid.Row="3" Margin="0,8,0,0"
                       Text="提示：放小闪电出门溜达可以捡到新宝贝，自留券由她在 QQ 聊天中自主掏出~"
                       FontFamily="Microsoft YaHei UI" FontSize="10.5" Foreground="#64748B" TextWrapping="Wrap"/>
        </Grid>
    </Border>
</Window>
"@

$reader = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
$window = [Windows.Markup.XamlReader]::Load($reader)

$laserReader = New-Object System.Xml.XmlNodeReader ([xml]$laserXaml)
$laserWindow = [Windows.Markup.XamlReader]::Load($laserReader)
$laserWindow.Add_SourceInitialized({
    $helper = New-Object System.Windows.Interop.WindowInteropHelper($laserWindow)
    [PetWinOverlay]::MakeClickThrough($helper.Handle)
})

$iconPath = Join-Path $AssetsDir "icon.ico"
if (Test-Path $iconPath) {
    $window.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create((New-Object System.Uri($iconPath)))
}

$petDropZone      = $window.FindName("PetDropZone")
$dropHalo         = $window.FindName("DropHalo")
$dropHintBadge    = $window.FindName("DropHintBadge")
$dropHintText     = $window.FindName("DropHintText")
$petImage         = $window.FindName("PetImage")
$petScale         = $window.FindName("PetScale")
$petRotate        = $window.FindName("PetRotate")
$bubbleBox        = $window.FindName("BubbleBox")
$bubbleText       = $window.FindName("BubbleText")
$heartPop         = $window.FindName("HeartPop")
$heartY           = $window.FindName("HeartY")
$giftBadge        = $window.FindName("GiftBadge")
$giftY            = $window.FindName("GiftY")
$milestoneBadge   = $window.FindName("MilestoneBadge")
$cockpitCard      = $window.FindName("CockpitCard")
$statusText       = $window.FindName("StatusText")
$pokeCountText    = $window.FindName("PokeCountText")
$affectionValText = $window.FindName("AffectionValText")
$feelingBadgeText = $window.FindName("FeelingBadgeText")
$pcWatchText      = $window.FindName("PcWatchText")
$outingInfoText   = $window.FindName("OutingInfoText")
$qqCard           = $window.FindName("QqCard")
$qqDot            = $window.FindName("QqDot")
$qqValText        = $window.FindName("QqValText")
$batValText       = $window.FindName("BatValText")
$tokenValText     = $window.FindName("TokenValText")
$cpuValText       = $window.FindName("CpuValText")
$memValText       = $window.FindName("MemValText")
$memBar           = $window.FindName("MemBar")
$diskValText      = $window.FindName("DiskValText")
$diskBar          = $window.FindName("DiskBar")
$bagReader = New-Object System.Xml.XmlNodeReader ([xml]$bagXaml)
$bagWindow = [Windows.Markup.XamlReader]::Load($bagReader)
$bagHeader        = $bagWindow.FindName("BagHeader")
$bagProgressBadge = $bagWindow.FindName("BagProgressBadge")
$btnBagRefresh    = $bagWindow.FindName("BtnBagRefresh")
$btnBagClose      = $bagWindow.FindName("BtnBagClose")
$btnTabBag        = $bagWindow.FindName("BtnTabBag")
$btnTabCodex      = $bagWindow.FindName("BtnTabCodex")
$bagScroll        = $bagWindow.FindName("BagScroll")
$bagListPanel     = $bagWindow.FindName("BagListPanel")
$codexPanel       = $bagWindow.FindName("CodexPanel")
$codexProgressTxt = $bagWindow.FindName("CodexProgressText")
$codexProgressBar = $bagWindow.FindName("CodexProgressBar")
$codexListPanel   = $bagWindow.FindName("CodexListPanel")
$bagStatusFooter  = $bagWindow.FindName("BagStatusFooter")

$btnFeedFish      = $window.FindName("BtnFeedFish")
$btnLookScreen    = $window.FindName("BtnLookScreen")
$peekIconImg      = $window.FindName("PeekIconImg")
$peekIconPath     = Join-Path $AssetsDir "peek_icon.png"
if ($peekIconImg -and (Test-Path $peekIconPath)) {
    $bi = New-Object System.Windows.Media.Imaging.BitmapImage
    $bi.BeginInit()
    $bi.UriSource = New-Object System.Uri($peekIconPath)
    $bi.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
    $bi.EndInit()
    $peekIconImg.Source = $bi
}
if ($btnLookScreen) { $btnLookScreen.Add_Click({ Trigger-LookScreen }) }
$btnBag           = $window.FindName("BtnBag")
$btnLifeAction    = $window.FindName("BtnLifeAction")
$btnLaser         = $window.FindName("BtnLaser")
$btnCloseCard     = $window.FindName("BtnCloseCard")
$btnOpenWeb       = $window.FindName("BtnOpenWeb")
$btnRefresh       = $window.FindName("BtnRefresh")
$btnHideCard      = $window.FindName("BtnHideCard")

# Initial position at bottom-right
$wa = [System.Windows.SystemParameters]::WorkArea
$window.Left = $wa.Right - $window.Width - 8
$window.Top  = $wa.Bottom - $window.Height - 4

# Preload all 8 sprites
$sprites = @{}
foreach ($mood in @("idle","happy","shy","angry","surprised","sleepy","dragged","dizzy")) {
    $p = Join-Path $AssetsDir "$mood.png"
    if (Test-Path $p) {
        $bi = New-Object System.Windows.Media.Imaging.BitmapImage
        $bi.BeginInit()
        $bi.UriSource = New-Object System.Uri($p)
        $bi.CacheOption = [System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
        $bi.EndInit()
        $bi.Freeze()
        $sprites[$mood] = $bi
    }
}

# Shared HttpClients
$http = New-Object System.Net.Http.HttpClient
$http.Timeout = [TimeSpan]::FromSeconds(3)
$uploadHttp = New-Object System.Net.Http.HttpClient
$uploadHttp.Timeout = [TimeSpan]::FromSeconds(20)
if (-not [string]::IsNullOrWhiteSpace($ApiToken)) {
    $http.DefaultRequestHeaders.Add("X-Api-Token", $ApiToken)
    $uploadHttp.DefaultRequestHeaders.Add("X-Api-Token", $ApiToken)
}

# State variables
$script:currentMood        = "idle"
$script:lastBubble         = ""
$script:bubbleUntil        = [DateTime]::MinValue
$script:petLockUntil       = [DateTime]::MinValue
$script:pokeCount          = 0
$script:lastClickAt        = [DateTime]::MinValue
$script:metricsProc        = $null
$script:pollTask           = $null
$script:probeTask          = $null
$script:actionTask         = $null
$script:actionKind         = ""
$script:hasGift            = $false
$script:outingState        = "home"
$script:tickCount          = 0
$script:probeEnabled       = $true
$script:clickThrough       = $false
$script:showMilestone      = $true
$script:lastTotalTok       = 0.0
$script:isExiting          = $false
$script:bagTask            = $null
$script:bagActiveTab       = "bag"
$script:tempAccessoryIcon  = ""
$script:tempAccessoryUntil = [DateTime]::MinValue
$script:antigravityUntil   = [DateTime]::MinValue
$script:partyEffectKind    = ""
$script:partyEffectUntil   = [DateTime]::MinValue
$script:lastPartyStepAt    = [DateTime]::MinValue
$script:lastQqOnline       = $true
$script:lastQqAlertAt      = [DateTime]::MinValue

# High-precision frame clock & cached display metrics (避免每帧重复查询系统 API)
$script:frameWatch         = [System.Diagnostics.Stopwatch]::StartNew()
$script:lastFrameMs        = 0.0
$script:lastIdleRenderMs   = 0.0
$script:phase              = 0.0
$script:dpiX               = 1.0
$script:dpiY               = 1.0
$script:bounds             = @{
    MinLeft = $wa.Left - 70.0
    MaxLeft = $wa.Right - 266.0
    MinTop  = $wa.Top - 440.0
    MaxTop  = $wa.Bottom - $window.Height - 4.0
    WorkTop = $wa.Top
}

# Physics & drag-shake variables (单位统一为 像素/秒)
$script:gravityEnabled     = $true
$script:isDragging         = $false
$script:hasDragged         = $false
$script:dragStartCurX      = 0.0
$script:dragStartCurY      = 0.0
$script:dragStartWinL      = 0.0
$script:dragStartWinT      = 0.0
$script:lastDragCurX       = 0.0
$script:lastDragCurY       = 0.0
$script:lastDragMs         = 0.0
$script:dragVx             = 0.0
$script:dragVy             = 0.0
$script:lastShakeDir       = 0
$script:shakeAccumDx       = 0.0
$script:shakeCount         = 0
$script:lastShakeAt        = [DateTime]::MinValue
$script:shakeCooldownUntil = [DateTime]::MinValue
$script:isFalling          = $false
$script:hardLanded         = $false
$script:velX               = 0.0
$script:velY               = 0.0

# Laser chase variables
$script:laserMode          = $false
$script:laserStamina       = 100.0
$script:laserPounceUntil   = [DateTime]::MinValue
$script:laserExhaustUntil  = [DateTime]::MinValue

function Refresh-DisplayCache {
    $src = [System.Windows.PresentationSource]::FromVisual($window)
    if ($src -ne $null -and $src.CompositionTarget -ne $null) {
        $script:dpiX = [double]$src.CompositionTarget.TransformToDevice.M11
        $script:dpiY = [double]$src.CompositionTarget.TransformToDevice.M22
    } else {
        $script:dpiX = 1.0
        $script:dpiY = 1.0
    }
    $w = [System.Windows.SystemParameters]::WorkArea
    $script:bounds = @{
        MinLeft = $w.Left - 70.0
        MaxLeft = $w.Right - 266.0
        MinTop  = $w.Top - 440.0
        MaxTop  = $w.Bottom - $window.Height - 4.0
        WorkTop = $w.Top
    }
}

$window.Add_SourceInitialized({ Refresh-DisplayCache })

function Get-CursorDip {
    $pos = [System.Windows.Forms.Cursor]::Position
    return @(([double]$pos.X / $script:dpiX), ([double]$pos.Y / $script:dpiY))
}

function Set-Mood([string]$m) {
    if (-not $sprites.ContainsKey($m)) {
        if ($m -eq "dragged" -and $sprites.ContainsKey("angry")) {
            $m = "angry"
        } elseif ($m -eq "dizzy" -and $sprites.ContainsKey("sleepy")) {
            $m = "sleepy"
        } else {
            $m = "idle"
        }
    }
    if ($script:currentMood -ne $m -or $petImage.Source -eq $null) {
        $script:currentMood = $m
        $petImage.Source = $sprites[$m]
    }
}

function Show-Bubble([string]$text, [int]$seconds = 6, [bool]$force = $false) {
    if ([string]::IsNullOrWhiteSpace($text)) { return }
    if ($force -and $cockpitCard.Visibility -eq [System.Windows.Visibility]::Visible) {
        $cockpitCard.Visibility = [System.Windows.Visibility]::Collapsed
    }
    if ($cockpitCard.Visibility -eq [System.Windows.Visibility]::Visible) { return }
    $bubbleText.Text = $text
    $bubbleBox.Visibility = [System.Windows.Visibility]::Visible
    $script:bubbleUntil = (Get-Date).AddSeconds($seconds)
}

function Update-Milestone([double]$tok) {
    $script:lastTotalTok = $tok
    if ($script:tempAccessoryIcon -and (Get-Date) -lt $script:tempAccessoryUntil) {
        $milestoneBadge.Text = $script:tempAccessoryIcon
        $milestoneBadge.Visibility = [System.Windows.Visibility]::Visible
        return
    }
    $script:tempAccessoryIcon = ""
    if (-not $script:showMilestone) {
        $milestoneBadge.Visibility = [System.Windows.Visibility]::Collapsed
        return
    }
    $icon = ""
    if ($tok -ge 10000000)     { $icon = "👑" } # 10M+ 赛博女皇
    elseif ($tok -ge 5000000)  { $icon = "💎" } # 5M+  吞金巨兽
    elseif ($tok -ge 3000000)  { $icon = "🌟" } # 3M+  星光大胃王
    elseif ($tok -ge 1000000)  { $icon = "🎀" } # 1M+  干饭能手

    if ($icon) {
        $milestoneBadge.Text = $icon
        $milestoneBadge.Visibility = [System.Windows.Visibility]::Visible
    } else {
        $milestoneBadge.Visibility = [System.Windows.Visibility]::Collapsed
    }
}

function Toggle-Milestone {
    $script:showMilestone = -not $script:showMilestone
    $label = if ($script:showMilestone) { "👑 开关里程碑头饰（当前：开）" } else { "👑 开关里程碑头饰（当前：关）" }
    if ($null -ne $miMilestone) { $miMilestone.Header = $label }
    if ($null -ne $tMilestone)  { $tMilestone.Text    = $label }
    Update-Milestone $script:lastTotalTok
}

function Toggle-ClickThrough {
    $script:clickThrough = -not $script:clickThrough
    $helper = New-Object System.Windows.Interop.WindowInteropHelper($window)

    if ($script:clickThrough) {
        if ($script:laserMode) { Toggle-LaserMode $true }
        $cockpitCard.Visibility = [System.Windows.Visibility]::Collapsed
        [PetWinOverlay]::SetClickThrough($helper.Handle, $true)
        $petImage.Opacity = 0.65
        if ($null -ne $miGhost) { $miGhost.Header = "👻 关闭防误触穿透（当前：开）" }
        if ($null -ne $tGhost)  { $tGhost.Text    = "👻 关闭防误触穿透（当前：开）" }
        Show-Bubble "防误触幽灵模式已开启！打完游戏记得去右下角托盘把我变回实体喵~" 5 $true
    } else {
        [PetWinOverlay]::SetClickThrough($helper.Handle, $false)
        $petImage.Opacity = if ($script:outingState -eq "outing") { 0.58 } else { 1.0 }
        if ($null -ne $miGhost) { $miGhost.Header = "👻 开启防误触穿透（当前：关）" }
        if ($null -ne $tGhost)  { $tGhost.Text    = "👻 开启防误触穿透（当前：关）" }
        Show-Bubble "恢复实体啦！又可以摸摸头了喵~" 4 $true
    }
}

function Play-JellyBounce([bool]$withHeart = $true, [string]$popIcon = "♥") {
    $animY = New-Object System.Windows.Media.Animation.DoubleAnimationUsingKeyFrames
    $animY.FillBehavior = [System.Windows.Media.Animation.FillBehavior]::Stop
    $animY.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame(0.86, [TimeSpan]::FromMilliseconds(90)))) | Out-Null
    $animY.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame(1.08, [TimeSpan]::FromMilliseconds(210)))) | Out-Null
    $animY.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame(1.00, [TimeSpan]::FromMilliseconds(360)))) | Out-Null
    $petScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $animY)

    $animX = New-Object System.Windows.Media.Animation.DoubleAnimationUsingKeyFrames
    $animX.FillBehavior = [System.Windows.Media.Animation.FillBehavior]::Stop
    $animX.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame(1.10, [TimeSpan]::FromMilliseconds(90)))) | Out-Null
    $animX.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame(0.95, [TimeSpan]::FromMilliseconds(210)))) | Out-Null
    $animX.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame(1.00, [TimeSpan]::FromMilliseconds(360)))) | Out-Null
    $petScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $animX)

    if ($withHeart) {
        $heartPop.Text = $popIcon
        $hOp = New-Object System.Windows.Media.Animation.DoubleAnimationUsingKeyFrames
        $hOp.FillBehavior = [System.Windows.Media.Animation.FillBehavior]::Stop
        $hOp.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame(1.0, [TimeSpan]::FromMilliseconds(80)))) | Out-Null
        $hOp.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame(0.0, [TimeSpan]::FromMilliseconds(750)))) | Out-Null
        $heartPop.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $hOp)

        $hMove = New-Object System.Windows.Media.Animation.DoubleAnimation(0, -34, [TimeSpan]::FromMilliseconds(750))
        $hMove.FillBehavior = [System.Windows.Media.Animation.FillBehavior]::Stop
        $heartY.BeginAnimation([System.Windows.Media.TranslateTransform]::YProperty, $hMove)
    }
}

function Play-LandSquash {
    $animY = New-Object System.Windows.Media.Animation.DoubleAnimationUsingKeyFrames
    $animY.FillBehavior = [System.Windows.Media.Animation.FillBehavior]::Stop
    $animY.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame(0.78, [TimeSpan]::FromMilliseconds(70)))) | Out-Null
    $animY.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame(1.07, [TimeSpan]::FromMilliseconds(170)))) | Out-Null
    $animY.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame(1.00, [TimeSpan]::FromMilliseconds(280)))) | Out-Null
    $petScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleYProperty, $animY)

    $animX = New-Object System.Windows.Media.Animation.DoubleAnimationUsingKeyFrames
    $animX.FillBehavior = [System.Windows.Media.Animation.FillBehavior]::Stop
    $animX.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame(1.18, [TimeSpan]::FromMilliseconds(70)))) | Out-Null
    $animX.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame(0.94, [TimeSpan]::FromMilliseconds(170)))) | Out-Null
    $animX.KeyFrames.Add((New-Object System.Windows.Media.Animation.LinearDoubleKeyFrame(1.00, [TimeSpan]::FromMilliseconds(280)))) | Out-Null
    $petScale.BeginAnimation([System.Windows.Media.ScaleTransform]::ScaleXProperty, $animX)
}

function Format-Tok([double]$n) {
    if ($n -ge 1000000) { return ("{0:N2}M tok" -f ($n / 1000000.0)) }
    if ($n -ge 1000)    { return ("{0:N1}K tok" -f ($n / 1000.0)) }
    return ("{0:N0} tok" -f $n)
}

function New-JsonContent([hashtable]$payload) {
    $json = $payload | ConvertTo-Json -Compress
    return New-Object System.Net.Http.StringContent($json, [System.Text.Encoding]::UTF8, "application/json")
}

function Invoke-ApiAction([string]$kind, [string]$endpoint, [hashtable]$payload = @{}) {
    if ($script:actionTask -ne $null -and -not $script:actionTask.IsCompleted) { return }
    try {
        $script:actionKind = $kind
        $content = New-JsonContent $payload
        $script:actionTask = $http.PostAsync("$ApiBase$endpoint", $content)
    } catch {
        $script:actionTask = $null
        $script:actionKind = ""
    }
}

function Send-FeedFile([string]$filePath, [string]$targetHint = "auto") {
    if ($script:actionTask -ne $null -and -not $script:actionTask.IsCompleted) {
        Show-Bubble "嘴里还有一口没咽下去呢，等两秒再喂喵~" 3 $true
        return
    }
    try {
        $fi = New-Object System.IO.FileInfo($filePath)
        if (-not $fi.Exists) { return }
        $ext = $fi.Extension.ToLowerInvariant()
        $isImg = $FeedImageExts -contains $ext
        $isAud = $FeedAudioExts -contains $ext
        if (-not $isImg -and -not $isAud) {
            Set-Mood "angry"
            $script:petLockUntil = (Get-Date).AddSeconds(3)
            Show-Bubble "唔！我不吃「$ext」文件啦，只吃图片和音频喵~" 4 $true
            return
        }
        if ($fi.Length -le 0) {
            Show-Bubble "这是个空文件啦，吞不饱的喵~" 3 $true
            return
        }
        if ($fi.Length -gt $FeedMaxBytes) {
            Show-Bubble "太大口啦（超过 10MB）吞不下喵~" 4 $true
            return
        }

        $bytes = [System.IO.File]::ReadAllBytes($filePath)
        $req = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Post, "$ApiBase/api/feed")
        $content = [System.Net.Http.ByteArrayContent]::new([byte[]]$bytes)
        $content.Headers.ContentType = New-Object System.Net.Http.Headers.MediaTypeHeaderValue("application/octet-stream")
        $req.Content = $content
        $nameB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($fi.Name))
        $req.Headers.Add("X-File-Name-B64", $nameB64)
        $req.Headers.Add("X-Feed-Target", $targetHint)

        $script:actionKind = "feed"
        $script:actionTask = $uploadHttp.SendAsync($req)
        Set-Mood "happy"
        $script:petLockUntil = (Get-Date).AddSeconds(4)
        Play-JellyBounce $true
        Show-Bubble "啊呜！正在把「$($fi.Name)」塞进黑豹 X2 里喵~" 4 $true
    } catch {
        Show-Bubble "吞咽失败了：$($_.Exception.Message)" 5 $true
        $script:actionTask = $null
        $script:actionKind = ""
    }
}

function Send-PcProbe {
    if (-not $script:probeEnabled) { return }
    if ($script:probeTask -ne $null -and -not $script:probeTask.IsCompleted) { return }
    try {
        $procName = [PetWinProbe]::GetActiveProcessName()
        $winTitle = [PetWinProbe]::GetActiveWindowTitle()
        $idleSec  = [PetWinProbe]::GetIdleSeconds()

        foreach ($kw in $PrivacyTitleKeywords) {
            if ($winTitle -and $winTitle.IndexOf($kw, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                $winTitle = ""
                break
            }
        }
        if ($winTitle.Length -gt 64) { $winTitle = $winTitle.Substring(0, 64) }

        $content = New-JsonContent @{
            process      = $procName
            title        = $winTitle
            idle_seconds = $idleSec
        }
        $script:probeTask = $http.PostAsync("$ApiBase/api/pc_activity", $content)
    } catch {
        $script:probeTask = $null
    }
}

function Toggle-LaserMode([bool]$forceOff = $false, [double]$initStamina = 100.0) {
    if ($forceOff -or $script:laserMode) {
        $wasOn = $script:laserMode
        $script:laserMode = $false
        $script:laserExhaustUntil = [DateTime]::MinValue
        try { $laserWindow.Hide() } catch {}
        $btnLaser.Content = "🔴 掏激光笔"
        $petRotate.Angle = 0
        if ($wasOn) {
            Refresh-DisplayCache
            if ($script:gravityEnabled -and $window.Top -lt ($script:bounds.MaxTop - 8.0)) {
                $script:lastFrameMs = $script:frameWatch.Elapsed.TotalMilliseconds
                $script:hardLanded  = $false
                $script:isFalling   = $true
                $script:velX        = 0.0
                $script:velY        = 0.0
            }
            if ((Get-Date) -gt $script:petLockUntil) { Set-Mood "idle" }
        }
        return
    }

    Refresh-DisplayCache
    $cockpitCard.Visibility = [System.Windows.Visibility]::Collapsed
    $script:isFalling = $false
    $script:isDragging = $false
    $script:laserMode = $true
    $script:laserStamina = $initStamina
    $script:laserPounceUntil = [DateTime]::MinValue
    $script:laserExhaustUntil = [DateTime]::MinValue
    $script:lastFrameMs = $script:frameWatch.Elapsed.TotalMilliseconds
    $btnLaser.Content = "⏹ 收激光笔"

    $cur = Get-CursorDip
    $laserWindow.Left = $cur[0] - 13.0
    $laserWindow.Top  = $cur[1] - 13.0
    try { $laserWindow.Show() } catch {}

    Set-Mood "happy"
    $script:petLockUntil = (Get-Date).AddSeconds(2)
    Play-JellyBounce $false
    Show-Bubble "！！小红点！！本喵要抓住它喵！！（点我或右键收起）" 4 $true
}

function Apply-StateData($data) {
    if ($null -eq $data) { return }

    $busyLocal = $script:isDragging -or $script:isFalling -or $script:laserMode
    if (-not $busyLocal -and (Get-Date) -gt $script:petLockUntil -and $data.mood) {
        Set-Mood ([string]$data.mood)
    }

    if ($data.bubble -and $data.bubble -ne $script:lastBubble) {
        $script:lastBubble = [string]$data.bubble
        if (-not $script:laserMode) {
            Show-Bubble $script:lastBubble 8 $false
            Play-JellyBounce $true
        }
    }

    $aff = if ($null -ne $data.affection) { [int]$data.affection } else { 0 }
    $affTitle = if ($data.affection_title) { [string]$data.affection_title } else { "新室友" }
    $fishToday = if ($null -ne $data.fish_today) { [int]$data.fish_today } else { 0 }
    $affectionValText.Text = "💖 好感 $aff · $affTitle"
    if ($fishToday -gt 0) {
        $feelingBadgeText.Text = "⚡ 黑豹 X2 永动机 · 🐟 今日 $fishToday 条小鱼干"
    } else {
        $feelingBadgeText.Text = "⚡ 黑豹 X2 原生永动机运行中"
    }

    if ($data.pc_online) {
        $pcLbl = [string]$data.pc_label
        $pcMin = if ($null -ne $data.pc_session_minutes) { [int]$data.pc_session_minutes } else { 0 }
        if ($data.pc_category -eq "away") {
            $pcWatchText.Text = "💻 PC 伴侣：$pcLbl"
        } else {
            $pcWatchText.Text = "💻 PC 伴侣：$pcLbl（${pcMin}m）"
        }
    } else {
        $pcWatchText.Text = if ($script:probeEnabled) { "💻 PC 伴侣：等待下次心跳..." } else { "💻 PC 伴侣：已暂停上报" }
    }

    $script:outingState = if ($data.outing_state) { [string]$data.outing_state } else { "home" }
    $script:hasGift     = [bool]$data.has_gift

    if ($script:hasGift) {
        $petImage.Opacity = if ($script:clickThrough) { 0.65 } else { 1.0 }
        $giftBadge.Visibility = [System.Windows.Visibility]::Visible
        $btnLifeAction.Content = "🎁 拆开礼物"
        $gTitle = if ($data.pending_gift_preview -and $data.pending_gift_preview.title) { [string]$data.pending_gift_preview.title } else { "神秘小礼物" }
        $outingInfoText.Text = "🎁 爪子里藏着：$gTitle"
        $statusText.Text = "叼回礼物"
    } elseif ($script:outingState -eq "outing") {
        $petImage.Opacity = if ($script:clickThrough) { 0.65 } else { 0.58 }
        $giftBadge.Visibility = [System.Windows.Visibility]::Collapsed
        $btnLifeAction.Content = "🐾 正在溜达..."
        $place = if ($data.outing_place) { [string]$data.outing_place } else { "外面" }
        $outingInfoText.Text = "🐾 动向：在「$place」溜达中"
        $statusText.Text = "出门中"
    } else {
        $petImage.Opacity = if ($script:clickThrough) { 0.65 } else { 1.0 }
        $giftBadge.Visibility = [System.Windows.Visibility]::Collapsed
        $btnLifeAction.Content = "🎒 放风出门"
        $act = if ($data.activity) { [string]$data.activity } else { "宅在黑豹 X2 里待机" }
        $outingInfoText.Text = "🐾 动向：$act"
    }
}

function Start-MetricsFetch {
    if ($script:metricsProc -ne $null -and -not $script:metricsProc.HasExited) { return }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "ssh.exe"
    $psi.Arguments = "-n -o BatchMode=yes -o ConnectTimeout=4 $TabletSSH `"bash /root/pet_metrics.sh`""
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    try {
        $script:metricsProc = [System.Diagnostics.Process]::Start($psi)
    } catch {
        $script:metricsProc = $null
    }
}

function Toggle-Cockpit {
    if ($script:laserMode) { Toggle-LaserMode $true }
    if ($cockpitCard.Visibility -eq [System.Windows.Visibility]::Visible) {
        $cockpitCard.Visibility = [System.Windows.Visibility]::Collapsed
    } else {
        Refresh-DisplayCache
        if ($window.Top -lt $script:bounds.WorkTop) { $window.Top = $script:bounds.WorkTop + 6 }
        $bubbleBox.Visibility = [System.Windows.Visibility]::Collapsed
        $cockpitCard.Visibility = [System.Windows.Visibility]::Visible
        Start-MetricsFetch
    }
}

function Trigger-ClaimGift { Invoke-ApiAction "claim" "/api/gift/claim" @{} }
function Trigger-Outing    { Invoke-ApiAction "outing" "/api/outing/trigger" @{} }
function Trigger-FeedFish {
    if ($script:actionTask -ne $null -and -not $script:actionTask.IsCompleted) {
        Show-Bubble "嘴里的小鱼干还没嚼完呢，等两秒再喂喵~" 3 $true
        return
    }
    Set-Mood "happy"
    $script:petLockUntil = (Get-Date).AddSeconds(5)
    Play-JellyBounce $true "🐟"
    Show-Bubble "咔哧咔哧！正在递小鱼干给小闪电喵~" 3 $true
    Invoke-ApiAction "feed_fish" "/api/feed_fish" @{
        count  = 1
        source = "pc_pet"
    }
}

$btnCloseCard.Add_Click({ $cockpitCard.Visibility = [System.Windows.Visibility]::Collapsed })
$btnHideCard.Add_Click({ $cockpitCard.Visibility = [System.Windows.Visibility]::Collapsed })
$btnRefresh.Add_Click({
    Start-MetricsFetch
    Send-PcProbe
})
$btnOpenWeb.Add_Click({ Start-Process $WebUiUrl })
$qqCard.Add_MouseLeftButtonUp({
    param($s, $e)
    Start-Process $NapCatUrl
    $e.Handled = $true
})

function New-Brush([string]$hex) {
    return (New-Object System.Windows.Media.BrushConverter).ConvertFromString($hex)
}

function Get-RarityColors([string]$rarity) {
    switch ($rarity) {
        "SSR" { return @("#FEF3C7", "#F59E0B", "#B45309") }
        "SR"  { return @("#EDE9FE", "#8B5CF6", "#6D28D9") }
        "R"   { return @("#E0F2FE", "#38BDF8", "#0369A1") }
        default { return @("#F1F5F9", "#CBD5E1", "#475569") }
    }
}

function Set-BagTab([string]$tab) {
    $script:bagActiveTab = $tab
    if ($tab -eq "bag") {
        $bagScroll.Visibility = [System.Windows.Visibility]::Visible
        $codexPanel.Visibility = [System.Windows.Visibility]::Collapsed
        $btnTabBag.Style = $bagWindow.Resources["TabActiveBtn"]
        $btnTabCodex.Style = $bagWindow.Resources["BagSoftBtn"]
    } else {
        $bagScroll.Visibility = [System.Windows.Visibility]::Collapsed
        $codexPanel.Visibility = [System.Windows.Visibility]::Visible
        $btnTabBag.Style = $bagWindow.Resources["BagSoftBtn"]
        $btnTabCodex.Style = $bagWindow.Resources["TabActiveBtn"]
    }
}

function Request-BagRefresh {
    if ($script:bagTask -ne $null -and -not $script:bagTask.IsCompleted) { return }
    try {
        $bagStatusFooter.Text = "正在同步黑豹 X2 里的背包与图鉴数据..."
        $script:bagTask = $http.GetStringAsync("$ApiBase/api/bag")
    } catch {
        $script:bagTask = $null
        $bagStatusFooter.Text = "连不上黑豹 X2 的 8099 接口，请检查插件是否已重载喵~"
    }
}

function Open-BagWindow([string]$tab = "bag") {
    if ($script:laserMode) { Toggle-LaserMode $true }
    $cockpitCard.Visibility = [System.Windows.Visibility]::Collapsed
    Set-BagTab $tab
    Refresh-DisplayCache
    $w = [System.Windows.SystemParameters]::WorkArea
    $left = $window.Left - $bagWindow.Width + 40
    if ($left -lt ($w.Left + 10)) { $left = $window.Left + $window.Width - 40 }
    if (($left + $bagWindow.Width) -gt ($w.Right - 10)) { $left = $w.Right - $bagWindow.Width - 10 }
    $top = $window.Top + 60
    if ($top -lt ($w.Top + 10)) { $top = $w.Top + 10 }
    if (($top + $bagWindow.Height) -gt ($w.Bottom - 10)) { $top = $w.Bottom - $bagWindow.Height - 10 }
    $bagWindow.Left = $left
    $bagWindow.Top  = $top
    $bagWindow.Show()
    $bagWindow.Activate()
    Request-BagRefresh
}

function Trigger-UseItem([string]$itemKey) {
    if ([string]::IsNullOrWhiteSpace($itemKey)) { return }
    if ($script:actionTask -ne $null -and -not $script:actionTask.IsCompleted) {
        Show-Bubble "小闪电正在忙着呢，等两秒再点喵~" 3 $true
        return
    }
    $bagStatusFooter.Text = "正在使用道具..."
    Invoke-ApiAction "use_item" "/api/item/use" @{ key = $itemKey }
}

function Trigger-PetEffect([string]$effect) {
    $now = Get-Date
    switch ($effect) {
        "fish_pop" {
            Set-Mood "happy"
            $script:petLockUntil = $now.AddSeconds(5)
            Play-JellyBounce $true "🐟"
        }
        "heart_burst" {
            Set-Mood "happy"
            $script:petLockUntil = $now.AddSeconds(5)
            Play-JellyBounce $true "💖"
        }
        "shy_bounce" {
            Set-Mood "shy"
            $script:petLockUntil = $now.AddSeconds(5)
            Play-JellyBounce $true "🌙"
        }
        "tail_party" {
            $script:partyEffectKind = "tail_party"
            $script:partyEffectUntil = $now.AddSeconds(10)
            $script:lastPartyStepAt = [DateTime]::MinValue
            $script:petLockUntil = $now.AddSeconds(11)
        }
        "catnip_dance" {
            $script:partyEffectKind = "catnip_dance"
            $script:partyEffectUntil = $now.AddSeconds(10)
            $script:lastPartyStepAt = [DateTime]::MinValue
            $script:petLockUntil = $now.AddSeconds(11)
        }
        "antigravity" {
            Refresh-DisplayCache
            $script:isFalling = $false
            $script:antigravityUntil = $now.AddSeconds(15)
            $script:petLockUntil = $now.AddSeconds(16)
            Set-Mood "surprised"
            Play-JellyBounce $true "🎈"
        }
        "ice_patch" {
            $script:tempAccessoryIcon = "❄️"
            $script:tempAccessoryUntil = $now.AddSeconds(60)
            Update-Milestone $script:lastTotalTok
            Set-Mood "happy"
            $script:petLockUntil = $now.AddSeconds(5)
            Play-JellyBounce $true "❄️"
        }
        "sunglasses" {
            $script:tempAccessoryIcon = "🕶️"
            $script:tempAccessoryUntil = $now.AddSeconds(120)
            Update-Milestone $script:lastTotalTok
            Set-Mood "happy"
            $script:petLockUntil = $now.AddSeconds(5)
            Play-JellyBounce $true "🕶️"
        }
        "turbo_laser" {
            try { $bagWindow.Hide() } catch {}
            Toggle-LaserMode $false 200.0
        }
        "fast_return" {
            Set-Mood "happy"
            $script:petLockUntil = $now.AddSeconds(5)
            Play-JellyBounce $true "🛹"
            try { $script:pollTask = $http.GetStringAsync("$ApiBase/api/state") } catch {}
        }
        "sync_refresh" {
            Start-MetricsFetch
            Send-PcProbe
            Set-Mood "happy"
            $script:petLockUntil = $now.AddSeconds(4)
            Play-JellyBounce $true "⚡"
        }
        default {
            Set-Mood "happy"
            $script:petLockUntil = $now.AddSeconds(4)
            Play-JellyBounce $true "✨"
        }
    }
}

function Add-BagSectionHeader([System.Windows.Controls.StackPanel]$panel, [string]$title, [string]$colorHex) {
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = $title
    $tb.FontFamily = New-Object System.Windows.Media.FontFamily("Microsoft YaHei UI")
    $tb.FontSize = 12
    $tb.FontWeight = [System.Windows.FontWeights]::Bold
    $tb.Foreground = New-Brush $colorHex
    $tb.Margin = New-Object System.Windows.Thickness(2, 4, 0, 6)
    [void]$panel.Children.Add($tb)
}

function Render-BagWindow($data) {
    if ($null -eq $data -or -not $data.ok) { return }

    $unlocked = [int]$data.summary.unlocked
    $total = [Math]::Max(1, [int]$data.summary.total)
    $pct = [int][Math]::Round($unlocked * 100.0 / $total)
    $bagProgressBadge.Text = "图鉴 $unlocked / $total"
    $codexProgressTxt.Text = "$unlocked / $total ($pct%)"
    $codexProgressBar.Width = [Math]::Max(6, [Math]::Min(326, 326 * $unlocked / $total))

    # --- Render Bag Tab ---
    $bagListPanel.Children.Clear()
    $usableCount = if ($data.bag) { @($data.bag).Count } else { 0 }
    $selfCount = if ($data.self_kept) { @($data.self_kept).Count } else { 0 }

    if ($usableCount -eq 0 -and $selfCount -eq 0) {
        $emptyBox = New-Object System.Windows.Controls.Border
        $emptyBox.Background = New-Brush "#F8FAFC"
        $emptyBox.BorderBrush = New-Brush "#E2E8F0"
        $emptyBox.BorderThickness = New-Object System.Windows.Thickness(1)
        $emptyBox.CornerRadius = New-Object System.Windows.CornerRadius(12)
        $emptyBox.Padding = New-Object System.Windows.Thickness(14, 18, 14, 18)
        $etb = New-Object System.Windows.Controls.TextBlock
        $etb.Text = "🎒 背包现在空空的喵~`n快放小闪电出门溜达，把宝贝叼回来吧！"
        $etb.FontFamily = New-Object System.Windows.Media.FontFamily("Microsoft YaHei UI")
        $etb.FontSize = 12
        $etb.Foreground = New-Brush "#64748B"
        $etb.TextAlignment = [System.Windows.TextAlignment]::Center
        $etb.TextWrapping = [System.Windows.TextWrapping]::Wrap
        $emptyBox.Child = $etb
        [void]$bagListPanel.Children.Add($emptyBox)
    }

    if ($usableCount -gt 0) {
        Add-BagSectionHeader $bagListPanel "✨ 可用道具（点击立即生效）" "#6D28D9"
        foreach ($item in @($data.bag)) {
            $cols = Get-RarityColors ([string]$item.rarity)
            $card = New-Object System.Windows.Controls.Border
            $card.Background = New-Brush "#FFFFFF"
            $card.BorderBrush = New-Brush $cols[1]
            $card.BorderThickness = New-Object System.Windows.Thickness(1.2)
            $card.CornerRadius = New-Object System.Windows.CornerRadius(12)
            $card.Padding = New-Object System.Windows.Thickness(10, 8, 10, 8)
            $card.Margin = New-Object System.Windows.Thickness(0, 0, 0, 7)

            $grid = New-Object System.Windows.Controls.Grid
            $c1 = New-Object System.Windows.Controls.ColumnDefinition
            $c1.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
            $c2 = New-Object System.Windows.Controls.ColumnDefinition
            $c2.Width = [System.Windows.GridLength]::Auto
            [void]$grid.ColumnDefinitions.Add($c1)
            [void]$grid.ColumnDefinitions.Add($c2)

            $leftStack = New-Object System.Windows.Controls.StackPanel
            $leftStack.Margin = New-Object System.Windows.Thickness(0, 0, 8, 0)

            $titleRow = New-Object System.Windows.Controls.StackPanel
            $titleRow.Orientation = [System.Windows.Controls.Orientation]::Horizontal

            $rBadge = New-Object System.Windows.Controls.Border
            $rBadge.Background = New-Brush $cols[0]
            $rBadge.CornerRadius = New-Object System.Windows.CornerRadius(6)
            $rBadge.Padding = New-Object System.Windows.Thickness(5, 1, 5, 1)
            $rBadge.Margin = New-Object System.Windows.Thickness(0, 0, 6, 0)
            $rTxt = New-Object System.Windows.Controls.TextBlock
            $rTxt.Text = [string]$item.rarity
            $rTxt.FontFamily = New-Object System.Windows.Media.FontFamily("Microsoft YaHei UI")
            $rTxt.FontSize = 10
            $rTxt.FontWeight = [System.Windows.FontWeights]::Bold
            $rTxt.Foreground = New-Brush $cols[2]
            $rBadge.Child = $rTxt
            [void]$titleRow.Children.Add($rBadge)

            $tTxt = New-Object System.Windows.Controls.TextBlock
            $tTxt.Text = "$($item.title)  ×$($item.count)"
            $tTxt.FontFamily = New-Object System.Windows.Media.FontFamily("Microsoft YaHei UI")
            $tTxt.FontSize = 12
            $tTxt.FontWeight = [System.Windows.FontWeights]::Bold
            $tTxt.Foreground = New-Brush "#0F172A"
            $tTxt.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
            [void]$titleRow.Children.Add($tTxt)
            [void]$leftStack.Children.Add($titleRow)

            $descTxt = New-Object System.Windows.Controls.TextBlock
            $descTxt.Text = if ($item.use_desc) { [string]$item.use_desc } else { [string]$item.content }
            $descTxt.FontFamily = New-Object System.Windows.Media.FontFamily("Microsoft YaHei UI")
            $descTxt.FontSize = 11
            $descTxt.Foreground = New-Brush "#475569"
            $descTxt.TextWrapping = [System.Windows.TextWrapping]::Wrap
            $descTxt.Margin = New-Object System.Windows.Thickness(0, 4, 0, 0)
            [void]$leftStack.Children.Add($descTxt)

            [System.Windows.Controls.Grid]::SetColumn($leftStack, 0)
            [void]$grid.Children.Add($leftStack)

            $useBtn = New-Object System.Windows.Controls.Button
            $useBtn.Content = "✨ 使用"
            $useBtn.Tag = [string]$item.key
            $useBtn.Style = $bagWindow.Resources["TabActiveBtn"]
            $useBtn.Padding = New-Object System.Windows.Thickness(10, 5, 10, 5)
            $useBtn.FontSize = 11
            $useBtn.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
            $useBtn.Add_Click({
                param($sender, $args)
                Trigger-UseItem ([string]$sender.Tag)
            })
            [System.Windows.Controls.Grid]::SetColumn($useBtn, 1)
            [void]$grid.Children.Add($useBtn)

            $card.Child = $grid
            [void]$bagListPanel.Children.Add($card)
        }
    }

    if ($selfCount -gt 0) {
        Add-BagSectionHeader $bagListPanel "🐱 小闪电自留券（由她在 QQ 聊天自主掏出）" "#DB2777"
        foreach ($item in @($data.self_kept)) {
            $cols = Get-RarityColors ([string]$item.rarity)
            $card = New-Object System.Windows.Controls.Border
            $card.Background = New-Brush "#FFF5F7"
            $card.BorderBrush = New-Brush "#FBCFE8"
            $card.BorderThickness = New-Object System.Windows.Thickness(1.2)
            $card.CornerRadius = New-Object System.Windows.CornerRadius(12)
            $card.Padding = New-Object System.Windows.Thickness(10, 8, 10, 8)
            $card.Margin = New-Object System.Windows.Thickness(0, 0, 0, 7)

            $stack = New-Object System.Windows.Controls.StackPanel
            $titleRow = New-Object System.Windows.Controls.StackPanel
            $titleRow.Orientation = [System.Windows.Controls.Orientation]::Horizontal

            $rBadge = New-Object System.Windows.Controls.Border
            $rBadge.Background = New-Brush $cols[0]
            $rBadge.CornerRadius = New-Object System.Windows.CornerRadius(6)
            $rBadge.Padding = New-Object System.Windows.Thickness(5, 1, 5, 1)
            $rBadge.Margin = New-Object System.Windows.Thickness(0, 0, 6, 0)
            $rTxt = New-Object System.Windows.Controls.TextBlock
            $rTxt.Text = [string]$item.rarity
            $rTxt.FontFamily = New-Object System.Windows.Media.FontFamily("Microsoft YaHei UI")
            $rTxt.FontSize = 10
            $rTxt.FontWeight = [System.Windows.FontWeights]::Bold
            $rTxt.Foreground = New-Brush $cols[2]
            $rBadge.Child = $rTxt
            [void]$titleRow.Children.Add($rBadge)

            $tTxt = New-Object System.Windows.Controls.TextBlock
            $tTxt.Text = "$($item.title)  ×$($item.count)"
            $tTxt.FontFamily = New-Object System.Windows.Media.FontFamily("Microsoft YaHei UI")
            $tTxt.FontSize = 12
            $tTxt.FontWeight = [System.Windows.FontWeights]::Bold
            $tTxt.Foreground = New-Brush "#831843"
            [void]$titleRow.Children.Add($tTxt)
            [void]$stack.Children.Add($titleRow)

            $descTxt = New-Object System.Windows.Controls.TextBlock
            $descTxt.Text = [string]$item.use_desc
            $descTxt.FontFamily = New-Object System.Windows.Media.FontFamily("Microsoft YaHei UI")
            $descTxt.FontSize = 11
            $descTxt.Foreground = New-Brush "#9D174D"
            $descTxt.TextWrapping = [System.Windows.TextWrapping]::Wrap
            $descTxt.Margin = New-Object System.Windows.Thickness(0, 4, 0, 0)
            [void]$stack.Children.Add($descTxt)

            $usedInfo = if ([int]$item.used_count -gt 0) { "🐱 闪电兜里珍藏中（已自主使用过 $($item.used_count) 次）" } else { "🐱 闪电兜里珍藏中（绝不骗她交券）" }
            $subTxt = New-Object System.Windows.Controls.TextBlock
            $subTxt.Text = $usedInfo
            $subTxt.FontFamily = New-Object System.Windows.Media.FontFamily("Microsoft YaHei UI")
            $subTxt.FontSize = 10.5
            $subTxt.Foreground = New-Brush "#BE185D"
            $subTxt.Margin = New-Object System.Windows.Thickness(0, 3, 0, 0)
            [void]$stack.Children.Add($subTxt)

            $card.Child = $stack
            [void]$bagListPanel.Children.Add($card)
        }
    }

    # --- Render Codex Tab ---
    $codexListPanel.Children.Clear()
    foreach ($c in @($data.codex)) {
        $isUnlocked = [bool]$c.unlocked
        $cols = Get-RarityColors ([string]$c.rarity)
        $card = New-Object System.Windows.Controls.Border
        $card.Background = if ($isUnlocked) { New-Brush "#FFFFFF" } else { New-Brush "#F8FAFC" }
        $card.BorderBrush = if ($isUnlocked) { New-Brush $cols[1] } else { New-Brush "#E2E8F0" }
        $card.BorderThickness = New-Object System.Windows.Thickness(1.1)
        $card.CornerRadius = New-Object System.Windows.CornerRadius(11)
        $card.Padding = New-Object System.Windows.Thickness(10, 7, 10, 7)
        $card.Margin = New-Object System.Windows.Thickness(0, 0, 0, 6)

        $stack = New-Object System.Windows.Controls.StackPanel
        $topRow = New-Object System.Windows.Controls.Grid

        $leftTitle = New-Object System.Windows.Controls.StackPanel
        $leftTitle.Orientation = [System.Windows.Controls.Orientation]::Horizontal

        $rBadge = New-Object System.Windows.Controls.Border
        $rBadge.Background = if ($isUnlocked) { New-Brush $cols[0] } else { New-Brush "#E2E8F0" }
        $rBadge.CornerRadius = New-Object System.Windows.CornerRadius(6)
        $rBadge.Padding = New-Object System.Windows.Thickness(5, 1, 5, 1)
        $rBadge.Margin = New-Object System.Windows.Thickness(0, 0, 6, 0)
        $rTxt = New-Object System.Windows.Controls.TextBlock
        $rTxt.Text = [string]$c.rarity
        $rTxt.FontFamily = New-Object System.Windows.Media.FontFamily("Microsoft YaHei UI")
        $rTxt.FontSize = 10
        $rTxt.FontWeight = [System.Windows.FontWeights]::Bold
        $rTxt.Foreground = if ($isUnlocked) { New-Brush $cols[2] } else { New-Brush "#64748B" }
        $rBadge.Child = $rTxt
        [void]$leftTitle.Children.Add($rBadge)

        $tTxt = New-Object System.Windows.Controls.TextBlock
        $tTxt.Text = if ($isUnlocked) { [string]$c.title } else { "🔒 ???" }
        $tTxt.FontFamily = New-Object System.Windows.Media.FontFamily("Microsoft YaHei UI")
        $tTxt.FontSize = 12
        $tTxt.FontWeight = [System.Windows.FontWeights]::Bold
        $tTxt.Foreground = if ($isUnlocked) { New-Brush "#0F172A" } else { New-Brush "#94A3B8" }
        [void]$leftTitle.Children.Add($tTxt)
        [void]$topRow.Children.Add($leftTitle)

        if ($isUnlocked) {
            $cntTxt = New-Object System.Windows.Controls.TextBlock
            $cntTxt.Text = "×$($c.count)"
            $cntTxt.HorizontalAlignment = [System.Windows.HorizontalAlignment]::Right
            $cntTxt.FontFamily = New-Object System.Windows.Media.FontFamily("Microsoft YaHei UI")
            $cntTxt.FontSize = 11
            $cntTxt.FontWeight = [System.Windows.FontWeights]::Bold
            $cntTxt.Foreground = New-Brush $cols[2]
            [void]$topRow.Children.Add($cntTxt)
        }
        [void]$stack.Children.Add($topRow)

        $descTxt = New-Object System.Windows.Controls.TextBlock
        $descTxt.Text = [string]$c.content
        $descTxt.FontFamily = New-Object System.Windows.Media.FontFamily("Microsoft YaHei UI")
        $descTxt.FontSize = 11
        $descTxt.Foreground = if ($isUnlocked) { New-Brush "#475569" } else { New-Brush "#94A3B8" }
        $descTxt.TextWrapping = [System.Windows.TextWrapping]::Wrap
        $descTxt.Margin = New-Object System.Windows.Thickness(0, 3, 0, 0)
        [void]$stack.Children.Add($descTxt)

        if ($isUnlocked -and $c.first_found_at) {
            $metaTxt = New-Object System.Windows.Controls.TextBlock
            $placePart = if ($c.last_place) { " · 最近捡于「$($c.last_place)」" } else { "" }
            $metaTxt.Text = "首次获得：$($c.first_found_at)$placePart"
            $metaTxt.FontFamily = New-Object System.Windows.Media.FontFamily("Microsoft YaHei UI")
            $metaTxt.FontSize = 10
            $metaTxt.Foreground = New-Brush "#94A3B8"
            $metaTxt.Margin = New-Object System.Windows.Thickness(0, 2, 0, 0)
            [void]$stack.Children.Add($metaTxt)
        }

        $card.Child = $stack
        [void]$codexListPanel.Children.Add($card)
    }

    $bagStatusFooter.Text = "同步完成 · 可用道具 $($data.summary.usable_count) 件 · 闪电自留券 $($data.summary.self_kept_count) 张"
}

$bagWindow.Add_Closing({
    param($s, $e)
    if (-not $script:isExiting) {
        $e.Cancel = $true
        $bagWindow.Hide()
    }
})
$bagHeader.Add_MouseLeftButtonDown({ try { $bagWindow.DragMove() } catch {} })
$btnBagClose.Add_Click({ $bagWindow.Hide() })
$btnBagRefresh.Add_Click({ Request-BagRefresh })
$btnTabBag.Add_Click({ Set-BagTab "bag" })
$btnTabCodex.Add_Click({ Set-BagTab "codex" })

$btnFeedFish.Add_Click({ Trigger-FeedFish })
$btnBag.Add_Click({ Open-BagWindow "bag" })
$btnLaser.Add_Click({ Toggle-LaserMode $false })

$btnLifeAction.Add_Click({
    if ($script:hasGift) {
        Trigger-ClaimGift
    } elseif ($script:outingState -eq "home") {
        Trigger-Outing
    } else {
        Show-Bubble "人家还在外面溜达呢，过会儿就带礼物回来喵~" 5 $true
    }
})

$giftBadge.Add_Click({ Trigger-ClaimGift })

$cockpitCard.Add_MouseLeftButtonDown({
    param($s, $e)
    if ($e.OriginalSource -isnot [System.Windows.Controls.Button]) {
        try { $window.DragMove() } catch {}
    }
})

# ==================================================================
# 玩法一：「张嘴投喂」桌面拖放传送门
# ==================================================================
$petDropZone.Add_DragEnter({
    param($s, $e)
    if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
        $files = $e.Data.GetData([System.Windows.DataFormats]::FileDrop)
        if ($files -and $files.Length -gt 0) {
            $ext = [System.IO.Path]::GetExtension($files[0]).ToLowerInvariant()
            $isImg = $FeedImageExts -contains $ext
            $isAud = $FeedAudioExts -contains $ext
            if ($isImg -or $isAud) {
                $e.Effects = [System.Windows.DragDropEffects]::Copy
                $dropHalo.Visibility = [System.Windows.Visibility]::Visible
                $dropHintBadge.Visibility = [System.Windows.Visibility]::Visible
                $isShift = (([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Shift) -ne 0)
                if ($isImg) {
                    $dropHintText.Text = if ($isShift) { "🖼 啊呜！松手吞进壁纸库~" } else { "🍖 啊呜！松手喂表情包(Shift=壁纸)" }
                } else {
                    $dropHintText.Text = "🎵 啊呜！松手喂猫叫/音乐~"
                }
                Set-Mood "happy"
                $script:petLockUntil = (Get-Date).AddSeconds(3)
                $petScale.ScaleX = 1.08
                $petScale.ScaleY = 1.08
                $e.Handled = $true
                return
            }
        }
    }
    $e.Effects = [System.Windows.DragDropEffects]::None
    $e.Handled = $true
})

$petDropZone.Add_DragOver({
    param($s, $e)
    if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
        $files = $e.Data.GetData([System.Windows.DataFormats]::FileDrop)
        if ($files -and $files.Length -gt 0) {
            $ext = [System.IO.Path]::GetExtension($files[0]).ToLowerInvariant()
            if (($FeedImageExts -contains $ext) -or ($FeedAudioExts -contains $ext)) {
                $e.Effects = [System.Windows.DragDropEffects]::Copy
                $isShift = (([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Shift) -ne 0)
                if ($FeedImageExts -contains $ext) {
                    $dropHintText.Text = if ($isShift) { "🖼 啊呜！松手吞进壁纸库~" } else { "🍖 啊呜！松手喂表情包(Shift=壁纸)" }
                }
                $e.Handled = $true
                return
            }
        }
    }
    $e.Effects = [System.Windows.DragDropEffects]::None
    $e.Handled = $true
})

$petDropZone.Add_DragLeave({
    param($s, $e)
    $dropHalo.Visibility = [System.Windows.Visibility]::Collapsed
    $dropHintBadge.Visibility = [System.Windows.Visibility]::Collapsed
    $petScale.ScaleX = 1.0
    $petScale.ScaleY = 1.0
})

$petDropZone.Add_Drop({
    param($s, $e)
    $dropHalo.Visibility = [System.Windows.Visibility]::Collapsed
    $dropHintBadge.Visibility = [System.Windows.Visibility]::Collapsed
    $petScale.ScaleX = 1.0
    $petScale.ScaleY = 1.0
    if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
        $files = $e.Data.GetData([System.Windows.DataFormats]::FileDrop)
        if ($files -and $files.Length -gt 0) {
            $isShift = (([System.Windows.Input.Keyboard]::Modifiers -band [System.Windows.Input.ModifierKeys]::Shift) -ne 0)
            $hint = if ($isShift) { "wallpaper" } else { "auto" }
            Send-FeedFile $files[0] $hint
        }
    }
    $e.Handled = $true
})

# ==================================================================
# 玩法二：「拎起来晃晕 + 自由落体」鼠标捕获（真 60FPS 速度追踪）
# ==================================================================
$petImage.Add_MouseLeftButtonDown({
    param($s, $e)
    if ($script:laserMode) {
        Toggle-LaserMode $true
        Set-Mood "shy"
        $script:petLockUntil = (Get-Date).AddSeconds(3)
        Play-JellyBounce $true
        Show-Bubble "抓到本喵啦！激光笔先收起来喵~" 4 $true
        $e.Handled = $true
        return
    }

    Refresh-DisplayCache
    $cur = Get-CursorDip
    $script:isDragging    = $true
    $script:hasDragged    = $false
    $script:isFalling     = $false
    $script:hardLanded    = $false
    $script:velX          = 0.0
    $script:velY          = 0.0
    $script:dragStartCurX = $cur[0]
    $script:dragStartCurY = $cur[1]
    $script:lastDragCurX  = $cur[0]
    $script:lastDragCurY  = $cur[1]
    $script:lastDragMs    = $script:frameWatch.Elapsed.TotalMilliseconds
    $script:dragStartWinL = $window.Left
    $script:dragStartWinT = $window.Top
    $script:dragVx        = 0.0
    $script:dragVy        = 0.0
    $script:lastShakeDir  = 0
    $script:shakeAccumDx  = 0.0
    $script:shakeCount    = 0
    [void]$petImage.CaptureMouse()
    $e.Handled = $true
})

$petImage.Add_MouseMove({
    param($s, $e)
    if (-not $script:isDragging) { return }
    $cur = Get-CursorDip
    $totalDx = $cur[0] - $script:dragStartCurX
    $totalDy = $cur[1] - $script:dragStartCurY

    if (-not $script:hasDragged) {
        if (([Math]::Abs($totalDx) + [Math]::Abs($totalDy)) -lt 6.0) { return }
        $script:hasDragged = $true
        $cockpitCard.Visibility = [System.Windows.Visibility]::Collapsed
        Set-Mood "dragged"
        $script:petLockUntil = (Get-Date).AddSeconds(2)
        Show-Bubble "喵哇？！怎么揪我后脖领子呀，放开我喵！" 2 $true
    }

    $nowMs = $script:frameWatch.Elapsed.TotalMilliseconds
    $moveDt = ($nowMs - $script:lastDragMs) / 1000.0
    $stepDx = $cur[0] - $script:lastDragCurX
    $stepDy = $cur[1] - $script:lastDragCurY
    $script:lastDragCurX = $cur[0]
    $script:lastDragCurY = $cur[1]
    $script:lastDragMs   = $nowMs

    if ($moveDt -gt 0.002 -and $moveDt -lt 0.25) {
        $instVx = $stepDx / $moveDt
        $instVy = $stepDy / $moveDt
        $script:dragVx = $script:dragVx * 0.62 + $instVx * 0.38
        $script:dragVy = $script:dragVy * 0.62 + $instVy * 0.38
    }

    $b = $script:bounds
    $newL = $script:dragStartWinL + $totalDx
    $newT = $script:dragStartWinT + $totalDy
    $window.Left = [Math]::Max($b.MinLeft, [Math]::Min($b.MaxLeft, $newL))
    $window.Top  = [Math]::Max($b.MinTop,  [Math]::Min($b.MaxTop,  $newT))

    # 拎起来时随实时水平速度平滑歪头
    $petRotate.Angle = [Math]::Max(-24.0, [Math]::Min(24.0, $script:dragVx * 0.022))

    # 高刷鼠标兼容的晃晕判定（累计单向位移达标后反向计数）
    if ([Math]::Abs($stepDx) -ge 1.5) {
        $dir = if ($stepDx -gt 0) { 1 } else { -1 }
        if ($script:lastShakeDir -eq 0 -or $dir -eq $script:lastShakeDir) {
            $script:shakeAccumDx += [Math]::Abs($stepDx)
            $script:lastShakeDir = $dir
        } else {
            $now = Get-Date
            if ($script:shakeAccumDx -ge 24.0) {
                if (($now - $script:lastShakeAt).TotalMilliseconds -lt 450) {
                    $script:shakeCount++
                } else {
                    $script:shakeCount = 1
                }
                $script:lastShakeAt = $now

                if ($script:shakeCount -ge 4 -and $now -gt $script:shakeCooldownUntil) {
                    $script:shakeCount = 0
                    $script:shakeCooldownUntil = $now.AddSeconds(4)
                    $script:petLockUntil = $now.AddSeconds(6)
                    Set-Mood "dizzy"
                    $dizzyLocal = @(
                        "呜哇别晃啦！脑浆都要摇匀了喵！！",
                        "停停停！眼前全是星星在转啦 >_<",
                        "晕晕晕…本喵要吐小鱼干啦！"
                    )
                    Show-Bubble ($dizzyLocal | Get-Random) 4 $true
                    Invoke-ApiAction "shake" "/api/shake" @{}
                }
            }
            $script:lastShakeDir = $dir
            $script:shakeAccumDx = [Math]::Abs($stepDx)
        }
    }
})

$petImage.Add_MouseLeftButtonUp({
    param($s, $e)
    if (-not $script:isDragging) { return }
    $script:isDragging = $false
    if ($petImage.IsMouseCaptured) { $petImage.ReleaseMouseCapture() }
    $petRotate.Angle = 0

    if (-not $script:hasDragged) {
        $now = Get-Date
        if (($now - $script:lastClickAt).TotalMilliseconds -lt 380) {
            $script:lastClickAt = [DateTime]::MinValue
            Toggle-Cockpit
        } else {
            $script:lastClickAt = $now
            $script:pokeCount++
            $pokeCountText.Text = "已被戳 $($script:pokeCount) 次"
            Set-Mood "shy"
            $script:petLockUntil = $now.AddSeconds(4)
            Play-JellyBounce $true
            $lines = @(
                "呜喵~ 老大摸头最舒服啦！",
                "唔…不要一直揉耳朵啦喵 > <",
                "蹭蹭老大~ 往我身上拖图还能投喂哦！",
                "嘿嘿，再摸一下就给你发小闪电喵~"
            )
            Show-Bubble ($lines | Get-Random) 4 $false
            try {
                $null = $http.PostAsync("$ApiBase/api/pet", (New-JsonContent @{}))
            } catch {}
        }
    } else {
        $b = $script:bounds
        if ($script:gravityEnabled -and $window.Top -lt ($b.MaxTop - 8.0)) {
            $nowMs = $script:frameWatch.Elapsed.TotalMilliseconds
            # 若松手前停顿超过 120ms，清空惯性让它垂直下落
            if (($nowMs - $script:lastDragMs) -gt 120.0) {
                $script:dragVx = 0.0
                $script:dragVy = 0.0
            }
            $script:lastFrameMs = $nowMs
            $script:hardLanded  = $false
            $script:isFalling   = $true
            $script:velX        = [Math]::Max(-1300.0, [Math]::Min(1300.0, $script:dragVx * 0.72))
            $script:velY        = [Math]::Max(-850.0,  [Math]::Min(500.0,  $script:dragVy * 0.50))
            if ($script:currentMood -eq "dragged") {
                Set-Mood "surprised"
                $script:petLockUntil = (Get-Date).AddSeconds(2)
            }
        } else {
            Play-LandSquash
            if ((Get-Date) -gt $script:petLockUntil) { Set-Mood "idle" }
        }
    }
    $e.Handled = $true
})

# ==================================================================
# 右键菜单
# ==================================================================
function Trigger-LookScreen {
    if ($script:lookScreenBusy) {
        Show-Bubble "本喵正在努力瞅老大屏幕呢，稍等一丢丢喵~" 3 $true
        return
    }
    $script:lookScreenBusy = $true
    Show-Bubble "👀 探头瞅一眼老大在干嘛喵~" 8 $true
    try {
        $bounds = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
        $bmp = New-Object System.Drawing.Bitmap($bounds.Width, $bounds.Height)
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $g.CopyFromScreen($bounds.Location, [System.Drawing.Point]::Empty, $bounds.Size)
        $g.Dispose()

        $maxW = 1280
        $finalBmp = $bmp
        if ($bounds.Width -gt $maxW) {
            $newH = [int]([Math]::Round($bounds.Height * ($maxW / [double]$bounds.Width)))
            $finalBmp = New-Object System.Drawing.Bitmap($maxW, $newH)
            $g2 = [System.Drawing.Graphics]::FromImage($finalBmp)
            $g2.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
            $g2.DrawImage($bmp, 0, 0, $maxW, $newH)
            $g2.Dispose()
            $bmp.Dispose()
        }

        $ms = New-Object System.IO.MemoryStream
        $codec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq "image/jpeg" } | Select-Object -First 1
        $encParams = New-Object System.Drawing.Imaging.EncoderParameters(1)
        $encParams.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, [long]70)
        $finalBmp.Save($ms, $codec, $encParams)
        $finalBmp.Dispose()
        $b64 = [Convert]::ToBase64String($ms.ToArray())
        $ms.Dispose()

        $winTitle = ""
        try {
            $fg = [Win32Activity]::GetForegroundWindow()
            $sb = New-Object System.Text.StringBuilder 256
            [void][Win32Activity]::GetWindowText($fg, $sb, $sb.Capacity)
            $winTitle = $sb.ToString()
        } catch {}

        $script:lookPs = [powershell]::Create()
        [void]$script:lookPs.AddScript({
            param($url, $token, $imgB64, $title)
            try {
                $headers = @{ "Content-Type" = "application/json; charset=utf-8" }
                if ($token) { $headers["Authorization"] = "Bearer $token" }
                $bodyObj = @{ image_base64 = $imgB64; window_title = $title } | ConvertTo-Json -Compress
                $bytes = [System.Text.Encoding]::UTF8.GetBytes($bodyObj)
                $resp = Invoke-RestMethod -Uri $url -Method Post -Headers $headers -Body $bytes -TimeoutSec 35
                return $resp
            } catch {
                return @{ ok = $false; error = $_.Exception.Message }
            }
        }).AddArgument("$ApiBase/api/look_screen").AddArgument($ApiToken).AddArgument($b64).AddArgument($winTitle)

        $script:lookAsync = $script:lookPs.BeginInvoke()
        $script:lookTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:lookTimer.Interval = [TimeSpan]::FromMilliseconds(300)
        $script:lookTimer.Add_Tick({
            if ($null -eq $script:lookAsync -or $script:lookAsync.IsCompleted) {
                if ($script:lookTimer) { $script:lookTimer.Stop() }
                try {
                    $res = $script:lookPs.EndInvoke($script:lookAsync)
                    if ($res -and $res.Count -gt 0 -and $res[0].ok) {
                        Show-Bubble ([string]$res[0].reply) 12 $true
                    } else {
                        $errMsg = if ($res -and $res.Count -gt 0 -and $res[0].error) { [string]$res[0].error } else { "未知错误" }
                        Show-Bubble "呜呜刚才没看清屏幕（$errMsg）~" 6 $true
                    }
                } catch {
                    Show-Bubble "看屏接口有点小卡顿，待会儿再试试喵~" 5 $true
                } finally {
                    if ($script:lookPs) { $script:lookPs.Dispose(); $script:lookPs = $null }
                    $script:lookAsync = $null
                    $script:lookScreenBusy = $false
                }
            }
        })
        $script:lookTimer.Start()
    } catch {
        $script:lookScreenBusy = $false
        Show-Bubble "截屏失败了喵：$($_.Exception.Message)" 5 $true
    }
}

$ctxMenu = New-Object System.Windows.Controls.ContextMenu

$miPanel = New-Object System.Windows.Controls.MenuItem
$miPanel.Header = "📊 展开 / 收起驾驶舱面板"
$miPanel.Add_Click({ Toggle-Cockpit })
$ctxMenu.Items.Add($miPanel) | Out-Null

$miLookScreen = New-Object System.Windows.Controls.MenuItem
$miLookScreen.Header = "👀 给小闪电看一眼屏幕"
$miLookScreen.Add_Click({ Trigger-LookScreen })
$ctxMenu.Items.Add($miLookScreen) | Out-Null

$miFeedFish = New-Object System.Windows.Controls.MenuItem
$miFeedFish.Header = "🐟 投喂小鱼干"
$miFeedFish.Add_Click({ Trigger-FeedFish })
$ctxMenu.Items.Add($miFeedFish) | Out-Null

$miBag = New-Object System.Windows.Controls.MenuItem
$miBag.Header = "🎒 打开背包 / 拾荒图鉴"
$miBag.Add_Click({ Open-BagWindow "bag" })
$ctxMenu.Items.Add($miBag) | Out-Null

$miGhost = New-Object System.Windows.Controls.MenuItem
$miGhost.Header = "👻 开启防误触穿透（当前：关）"
$miGhost.Add_Click({ Toggle-ClickThrough })
$ctxMenu.Items.Add($miGhost) | Out-Null

$miMilestone = New-Object System.Windows.Controls.MenuItem
$miMilestone.Header = "👑 开关里程碑头饰（当前：开）"
$miMilestone.Add_Click({ Toggle-Milestone })
$ctxMenu.Items.Add($miMilestone) | Out-Null

$miLaser = New-Object System.Windows.Controls.MenuItem
$miLaser.Header = "🔴 掏出 / 收起激光笔"
$miLaser.Add_Click({ Toggle-LaserMode $false })
$ctxMenu.Items.Add($miLaser) | Out-Null

$miGift = New-Object System.Windows.Controls.MenuItem
$miGift.Header = "🎁 拆开小闪电的礼物"
$miGift.Add_Click({ Trigger-ClaimGift })
$ctxMenu.Items.Add($miGift) | Out-Null

$miOuting = New-Object System.Windows.Controls.MenuItem
$miOuting.Header = "🎒 放小闪电出门溜达"
$miOuting.Add_Click({ Trigger-Outing })
$ctxMenu.Items.Add($miOuting) | Out-Null

$miGravity = New-Object System.Windows.Controls.MenuItem
$miGravity.Header = "🪂 开关自由落体重力（当前：开）"
$miGravity.Add_Click({
    $script:gravityEnabled = -not $script:gravityEnabled
    $miGravity.Header = if ($script:gravityEnabled) { "🪂 开关自由落体重力（当前：开）" } else { "🪂 开关自由落体重力（当前：关）" }
    $msg = if ($script:gravityEnabled) { "重力恢复啦，半空松手我会掉回任务栏哦~" } else { "浮空模式开启！现在可以把我停在屏幕任意位置啦~" }
    Show-Bubble $msg 4 $true
})
$ctxMenu.Items.Add($miGravity) | Out-Null

$miProbe = New-Object System.Windows.Controls.MenuItem
$miProbe.Header = "💻 暂停 / 恢复 PC 进程伴侣"
$miProbe.Add_Click({
    $script:probeEnabled = -not $script:probeEnabled
    if ($script:probeEnabled) {
        Send-PcProbe
        Show-Bubble "PC 进程伴侣已恢复，本喵继续陪你喵~" 4 $true
    } else {
        Show-Bubble "好哒，我先闭上眼睛不偷看你屏幕啦~" 4 $true
    }
})
$ctxMenu.Items.Add($miProbe) | Out-Null

$ctxMenu.Items.Add((New-Object System.Windows.Controls.Separator)) | Out-Null

foreach ($pair in @(
    @("日常呆萌 (idle)", "idle"),
    @("开心星星眼 (happy)", "happy"),
    @("摸头害羞 (shy)", "shy"),
    @("炸毛哈气 (angry)", "angry"),
    @("大眼震惊 (surprised)", "surprised"),
    @("闭眼打盹 (sleepy)", "sleepy"),
    @("抓狂被拎 (dragged)", "dragged"),
    @("眼冒金星 (dizzy)", "dizzy")
)) {
    $mi = New-Object System.Windows.Controls.MenuItem
    $mi.Header = $pair[0]
    $mi.Tag = $pair[1]
    $mi.Add_Click({
        param($sender, $args)
        $script:petLockUntil = (Get-Date).AddSeconds(8)
        Set-Mood $sender.Tag
        Play-JellyBounce $false
    })
    $ctxMenu.Items.Add($mi) | Out-Null
}

$ctxMenu.Items.Add((New-Object System.Windows.Controls.Separator)) | Out-Null
$miTop = New-Object System.Windows.Controls.MenuItem
$miTop.Header = "切换窗口置顶"
$miTop.Add_Click({ $window.Topmost = -not $window.Topmost })
$ctxMenu.Items.Add($miTop) | Out-Null

$miExit = New-Object System.Windows.Controls.MenuItem
$miExit.Header = "退出小闪电桌宠"
$miExit.Add_Click({ $window.Close() })
$ctxMenu.Items.Add($miExit) | Out-Null
$petImage.ContextMenu = $ctxMenu

# ==================================================================
# 真 60FPS+ VSync 渲染循环（坠落 / 追激光笔满帧运行，待机自动省电）
# ==================================================================
Set-Mood "idle"
Show-Bubble "真 60 帧 VSync 物理版上线啦！右键可开防误触穿透喵~" 6 $false
Start-MetricsFetch
Send-PcProbe

$script:lastFrameMs = $script:frameWatch.Elapsed.TotalMilliseconds
$script:renderHandler = [System.EventHandler]{
    param($s, $e)
    if ($window.Visibility -ne [System.Windows.Visibility]::Visible) { return }

    $nowMs = $script:frameWatch.Elapsed.TotalMilliseconds
    $isFloating = ($script:antigravityUntil -ne [DateTime]::MinValue) -and ((Get-Date) -lt $script:antigravityUntil)
    $activeMotion = $script:isFalling -or $script:laserMode -or $isFloating

    # 待机呼吸时节流至 ~30FPS 省电；坠落和追激光笔时吃满 VSync 60FPS+
    if (-not $activeMotion) {
        if (($nowMs - $script:lastIdleRenderMs) -lt 32.0) { return }
        $script:lastIdleRenderMs = $nowMs
    }

    $dt = ($nowMs - $script:lastFrameMs) / 1000.0
    $script:lastFrameMs = $nowMs
    if ($dt -le 0.0) { return }
    if ($dt -gt 0.05) { $dt = 0.05 }

    $script:phase += 2.2 * $dt

    # 1. 待机呼吸与礼物浮动
    if (-not $script:isDragging -and -not $activeMotion) {
        $petScale.ScaleY = 1.0 + 0.021 * [Math]::Sin($script:phase)
        $petRotate.Angle = 1.1 * [Math]::Sin($script:phase * 0.5)
    }
    if ($giftBadge.Visibility -eq [System.Windows.Visibility]::Visible) {
        $giftY.Y = 3.5 * [Math]::Sin($script:phase * 1.4)
    }

    # 1.5 反重力气球失重漂浮特效
    if ($script:antigravityUntil -ne [DateTime]::MinValue) {
        if ((Get-Date) -lt $script:antigravityUntil) {
            $b = $script:bounds
            $targetTop = [Math]::Max($b.WorkTop + 16.0, $window.Top - 75.0 * $dt)
            $window.Top = $targetTop
            $petRotate.Angle = 10.0 * [Math]::Sin($script:phase * 1.8)
        } else {
            $script:antigravityUntil = [DateTime]::MinValue
            $petRotate.Angle = 0
            if ($script:gravityEnabled -and $window.Top -lt ($script:bounds.MaxTop - 8.0)) {
                $script:isFalling = $true
                $script:velX = 0.0
                $script:velY = 0.0
            }
        }
    }

    # 2. 真 60FPS 自由落体与弹跳物理
    if ($script:isFalling) {
        $b = $script:bounds
        $script:velY += 2400.0 * $dt
        $newL = $window.Left + ($script:velX * $dt)
        $newT = $window.Top  + ($script:velY * $dt)

        if ($newL -lt $b.MinLeft) {
            $newL = $b.MinLeft
            $script:velX = [Math]::Abs($script:velX) * 0.62
        } elseif ($newL -gt $b.MaxLeft) {
            $newL = $b.MaxLeft
            $script:velX = -[Math]::Abs($script:velX) * 0.62
        }

        if ($newT -lt $b.MinTop) {
            $newT = $b.MinTop
            $script:velY = [Math]::Abs($script:velY) * 0.35
        }

        $petRotate.Angle = [Math]::Max(-18.0, [Math]::Min(18.0, $script:velX * 0.02))

        if ($newT -ge $b.MaxTop) {
            $newT = $b.MaxTop
            if ($script:velY -gt 1050.0) {
                $script:hardLanded = $true
            }
            if ([Math]::Abs($script:velY) -gt 135.0) {
                $script:velY = -$script:velY * 0.40
                $script:velX = $script:velX * 0.72
                Play-LandSquash
            } else {
                $script:isFalling = $false
                $script:velX = 0.0
                $script:velY = 0.0
                $petRotate.Angle = 0
                Play-LandSquash
                if ($script:hardLanded) {
                    $script:hardLanded = $false
                    Set-Mood "dizzy"
                    $script:petLockUntil = (Get-Date).AddSeconds(3.5)
                    Show-Bubble "啪叽！！从这么高摔下来眼冒金星啦喵…" 4 $true
                } elseif ($script:currentMood -eq "surprised" -or $script:currentMood -eq "dragged") {
                    Set-Mood "idle"
                }
            }
        }
        $window.Left = $newL
        $window.Top  = $newT
    }

    # 3. 真 60FPS 「掏出激光笔」桌面追红点
    if ($script:laserMode) {
        $now = Get-Date
        $cur = Get-CursorDip
        $jitterX = 2.0 * [Math]::Sin($script:phase * 3.1)
        $jitterY = 2.0 * [Math]::Cos($script:phase * 2.7)
        $laserWindow.Left = $cur[0] - 13.0 + $jitterX
        $laserWindow.Top  = $cur[1] - 13.0 + $jitterY

        if ($script:laserExhaustUntil -ne [DateTime]::MinValue) {
            if ($now -ge $script:laserExhaustUntil) {
                Toggle-LaserMode $true
            }
        } elseif ($now -ge $script:laserPounceUntil) {
            $petCenterX = $window.Left + ($window.Width / 2.0)
            $petCenterY = $window.Top  + ($window.Height - 95.0)
            $dx = $cur[0] - $petCenterX
            $dy = $cur[1] - $petCenterY
            $dist = [Math]::Sqrt($dx * $dx + $dy * $dy)

            if ($dist -lt 34.0) {
                $script:laserPounceUntil = $now.AddMilliseconds(750)
                Set-Mood "surprised"
                Play-JellyBounce $false
                $pounceLines = @(
                    "抓到啦！！…咦，爪子下面怎么是空的喵？",
                    "啪叽！按住小红点啦…欸怎么又跑了！",
                    "看招！小闪电飞扑喵~"
                )
                Show-Bubble ($pounceLines | Get-Random) 2 $true
                $script:laserStamina -= 12.0
            } else {
                $speed = [Math]::Min(820.0, [Math]::Max(260.0, $dist * 4.2))
                $stepX = ($dx / $dist) * $speed * $dt
                $stepY = ($dy / $dist) * $speed * $dt
                $b = $script:bounds
                $window.Left = [Math]::Max($b.MinLeft, [Math]::Min($b.MaxLeft, $window.Left + $stepX))
                $window.Top  = [Math]::Max($b.MinTop,  [Math]::Min($b.MaxTop,  $window.Top  + $stepY))

                $petRotate.Angle = [Math]::Max(-14.0, [Math]::Min(14.0, ($dx / $dist) * 12.0))
                $petScale.ScaleY = 1.0 + 0.055 * [Math]::Abs([Math]::Sin($script:phase * 4.5))
                Set-Mood "happy"
                $script:laserStamina -= 7.0 * $dt
            }

            if ($script:laserStamina -le 0.0) {
                $script:laserExhaustUntil = $now.AddSeconds(4.5)
                $petRotate.Angle = 0
                Set-Mood "dizzy"
                $script:petLockUntil = $now.AddSeconds(6)
                Show-Bubble "呼…呼…晕了晕了转圈圈…彻底没力气啦喵…" 4 $true
            }
        }
    }
}
[System.Windows.Media.CompositionTarget]::add_Rendering($script:renderHandler)

# ==================================================================
# 独立 UI / 异步网络与 SSH 回收定时器（100ms，不拖累 60FPS 物理渲染）
# ==================================================================
$uiTimer = New-Object System.Windows.Threading.DispatcherTimer
$uiTimer.Interval = [TimeSpan]::FromMilliseconds(100)
$uiTimer.Add_Tick({
    $now = Get-Date

    if ($bubbleBox.Visibility -eq [System.Windows.Visibility]::Visible -and $now -gt $script:bubbleUntil) {
        $bubbleBox.Visibility = [System.Windows.Visibility]::Collapsed
    }
    if (-not $script:isDragging -and -not $script:isFalling -and -not $script:laserMode) {
        if ($script:petLockUntil -ne [DateTime]::MinValue -and $now -gt $script:petLockUntil) {
            $script:petLockUntil = [DateTime]::MinValue
            Set-Mood "idle"
        }
    }

    # 临时头饰（冰贴 / 墨镜）到期恢复
    if ($script:tempAccessoryIcon -and $now -ge $script:tempAccessoryUntil) {
        $script:tempAccessoryIcon = ""
        Update-Milestone $script:lastTotalTok
    }

    # 周期性蹦迪特效（翘尾巴重力贴 / 猫薄荷糖）
    if ($script:partyEffectKind -and $now -lt $script:partyEffectUntil) {
        if (($now - $script:lastPartyStepAt).TotalMilliseconds -ge 650) {
            $script:lastPartyStepAt = $now
            if ($script:partyEffectKind -eq "tail_party") {
                Set-Mood $(if ((Get-Random -Maximum 2) -eq 0) { "happy" } else { "shy" })
                Play-JellyBounce $true "⭐"
            } else {
                $mList = @("happy", "surprised", "shy")
                Set-Mood ($mList | Get-Random)
                Play-JellyBounce $true "♥"
            }
        }
    } elseif ($script:partyEffectKind) {
        $script:partyEffectKind = ""
    }

    # 回收异步背包/图鉴拉取结果
    if ($script:bagTask -ne $null -and $script:bagTask.IsCompleted) {
        try {
            if ($script:bagTask.Status -eq [System.Threading.Tasks.TaskStatus]::RanToCompletion) {
                $bData = $script:bagTask.Result | ConvertFrom-Json
                Render-BagWindow $bData
            } else {
                $bagStatusFooter.Text = "同步背包失败，请确认黑豹 X2 8099 插件已更新并重载喵~"
            }
        } catch {
            $bagStatusFooter.Text = "解析背包数据失败，请检查黑豹 X2 插件版本喵~"
        }
        $script:bagTask = $null
    }

    # 回收异步 POST 结果（拆礼物 / 放风 / 投喂 / 使用道具 / 晃晕）
    if ($script:actionTask -ne $null -and $script:actionTask.IsCompleted) {
        $kind = $script:actionKind
        try {
            if ($script:actionTask.Status -eq [System.Threading.Tasks.TaskStatus]::RanToCompletion) {
                $resp = $script:actionTask.Result
                $jsonStr = $resp.Content.ReadAsStringAsync().GetAwaiter().GetResult()
                $res = $jsonStr | ConvertFrom-Json
                if ($res) {
                    Apply-StateData $res
                    if ($kind -eq "claim" -and $res.ok -and $res.gift) {
                        $script:petLockUntil = (Get-Date).AddSeconds(6)
                        Set-Mood "happy"
                        Play-JellyBounce $true
                        $gText = "🎁【$($res.gift.rarity)】$($res.gift.title)`n$($res.gift.content)"
                        $script:lastBubble = [string]$res.bubble
                        Show-Bubble $gText 10 $true
                        if ($bagWindow.Visibility -eq [System.Windows.Visibility]::Visible) { Request-BagRefresh }
                    } elseif ($kind -eq "feed" -and $res.message) {
                        $script:petLockUntil = (Get-Date).AddSeconds(5)
                        Set-Mood $(if ($res.ok) { "happy" } else { "angry" })
                        Play-JellyBounce ([bool]$res.ok)
                        $script:lastBubble = [string]$res.message
                        Show-Bubble ([string]$res.message) 6 $true
                    } elseif ($kind -eq "feed_fish") {
                        $script:petLockUntil = (Get-Date).AddSeconds(6)
                        Set-Mood $(if ($res.ok) { "happy" } else { "shy" })
                        Play-JellyBounce ([bool]$res.ok) "🐟"
                        $msg = if ($res.message) { [string]$res.message } elseif ($res.bubble) { [string]$res.bubble } else { "咔哧咔哧！小鱼干真香喵~" }
                        $script:lastBubble = $msg
                        Show-Bubble $msg 7 $true
                    } elseif ($kind -eq "use_item") {
                        $msg = if ($res.message) { [string]$res.message } else { "道具使用成功喵~" }
                        if ($res.ok) {
                            $script:lastBubble = $msg
                            Show-Bubble $msg 7 $true
                            Trigger-PetEffect ([string]$res.pet_effect)
                        } else {
                            Show-Bubble $msg 5 $true
                        }
                        if ($bagWindow.Visibility -eq [System.Windows.Visibility]::Visible) {
                            Request-BagRefresh
                        }
                    } elseif ($kind -eq "shake" -and $res.ok) {
                        Set-Mood "dizzy"
                        $script:petLockUntil = (Get-Date).AddSeconds(5)
                    } elseif ($kind -ne "shake" -and $res.message) {
                        Play-JellyBounce $false
                        Show-Bubble ([string]$res.message) 7 $true
                    }
                }
            }
        } catch {
            if ($kind -eq "feed") {
                Show-Bubble "投喂连不上黑豹 X2 8099 接口啦，检查下插件重载了没喵~" 5 $true
            } elseif ($kind -eq "feed_fish") {
                Show-Bubble "小鱼干没递过去！连不上黑豹 X2 8099 接口喵~" 5 $true
            }
        }
        $script:actionTask = $null
        $script:actionKind = ""
    }

    # 回收 SSH 硬件指标
    if ($script:metricsProc -ne $null -and $script:metricsProc.HasExited) {
        try {
            $out = $script:metricsProc.StandardOutput.ReadToEnd().Trim()
            if ($out.StartsWith("{")) {
                $m = $out | ConvertFrom-Json
                $tmp = [double]$m.temp / 10.0
                $batValText.Text = ("{0:N1}°C" -f $tmp)
                if ($tmp -ge 65.0) {
                    $batValText.Foreground = [System.Windows.Media.Brushes]::OrangeRed
                } else {
                    $batValText.Foreground = (New-Object System.Windows.Media.BrushConverter).ConvertFromString("#059669")
                }

                $isQqOn = ($null -ne $m.qqOnline -and [int]$m.qqOnline -eq 1)
                if ($isQqOn) {
                    $qqDot.Fill = (New-Object System.Windows.Media.BrushConverter).ConvertFromString("#10B981")
                    $qqValText.Text = "在线中"
                    $qqValText.Foreground = (New-Object System.Windows.Media.BrushConverter).ConvertFromString("#059669")
                    $script:lastQqOnline = $true
                } else {
                    $qqDot.Fill = (New-Object System.Windows.Media.BrushConverter).ConvertFromString("#EF4444")
                    $qqValText.Text = "已掉线"
                    $qqValText.Foreground = (New-Object System.Windows.Media.BrushConverter).ConvertFromString("#DC2626")
                    if ($script:lastQqOnline -or ((Get-Date) - $script:lastQqAlertAt).TotalMinutes -ge 10) {
                        $script:lastQqOnline = $false
                        $script:lastQqAlertAt = Get-Date
                        Set-Mood "angry"
                        $script:petLockUntil = (Get-Date).AddSeconds(8)
                        Show-Bubble "呜哇老大我 QQ 掉线啦！点驾驶舱「QQ 状态」一键去 SnowLuma 看看喵！" 10 $true
                    }
                }
                $cpuValText.Text = "load " + $m.load
                $mTot = [double]$m.memTot
                $mUsed = [Math]::Max(0, $mTot - [double]$m.memAvail)
                $mPct = [int]([Math]::Round($mUsed * 100.0 / [Math]::Max(1, $mTot)))
                $memValText.Text = ("{0:N1}G / {1:N1}G ($mPct%)" -f ($mUsed/1024.0), ($mTot/1024.0))
                $memBar.Width = [Math]::Max(6, [Math]::Min(284, 284 * $mPct / 100.0))
                $dTot = [double]$m.diskTotK / 1048576.0
                $dUsed = [double]$m.diskUsedK / 1048576.0
                $dPct = [int]($m.diskPct -replace '%','')
                $diskValText.Text = ("{0:N1}G / {1:N1}G ($dPct%)" -f $dUsed, $dTot)
                $diskBar.Width = [Math]::Max(6, [Math]::Min(284, 284 * $dPct / 100.0))
                if ($script:outingState -eq "home" -and -not $script:hasGift) {
                    $statusText.Text = if ([int]$m.up -gt 0) { "在线中" } else { "离线" }
                }
                $totTok = 0.0
                if ($m.tok -and $m.tok.days) {
                    foreach ($d in $m.tok.days) { $totTok += [double]$d.total }
                }
                $tokenValText.Text = Format-Tok $totTok
                Update-Milestone $totTok
            }
        } catch {}
        $script:metricsProc.Dispose()
        $script:metricsProc = $null
    }
})
$uiTimer.Start()

# Poll tablet pet API every 3s + PC probe every 30s
$pollTimer = New-Object System.Windows.Threading.DispatcherTimer
$pollTimer.Interval = [TimeSpan]::FromSeconds(3)
$pollTimer.Add_Tick({
    $script:tickCount++
    if ($cockpitCard.Visibility -eq [System.Windows.Visibility]::Visible -and ($script:tickCount % 10 -eq 0)) {
        Start-MetricsFetch
    }
    if ($script:tickCount % 10 -eq 1) {
        Send-PcProbe
    }
    if ($script:probeTask -ne $null -and $script:probeTask.IsCompleted) {
        $script:probeTask = $null
    }

    try {
        if ($script:pollTask -ne $null -and $script:pollTask.IsCompleted) {
            if ($script:pollTask.Status -eq [System.Threading.Tasks.TaskStatus]::RanToCompletion) {
                $data = $script:pollTask.Result | ConvertFrom-Json
                Apply-StateData $data
            }
            $script:pollTask = $null
        }
        if ($script:pollTask -eq $null) {
            $script:pollTask = $http.GetStringAsync("$ApiBase/api/state")
        }
    } catch { $script:pollTask = $null }
})
$pollTimer.Start()

# System tray icon
$tray = New-Object System.Windows.Forms.NotifyIcon
if (Test-Path $iconPath) {
    $tray.Icon = New-Object System.Drawing.Icon($iconPath)
} else {
    $tray.Icon = [System.Drawing.SystemIcons]::Application
}
$tray.Text = "小闪电桌宠"
$tray.Visible = $true

$trayMenu = New-Object System.Windows.Forms.ContextMenuStrip
$tCard = $trayMenu.Items.Add("展开 / 收起驾驶舱面板")
$tCard.Add_Click({ Toggle-Cockpit })
$tLookScreen = $trayMenu.Items.Add("👀 给小闪电看一眼屏幕")
$tLookScreen.Add_Click({ Trigger-LookScreen })
$tFeedFish = $trayMenu.Items.Add("🐟 投喂小鱼干")
$tFeedFish.Add_Click({ Trigger-FeedFish })
$tBag = $trayMenu.Items.Add("🎒 打开背包 / 拾荒图鉴")
$tBag.Add_Click({ Open-BagWindow "bag" })
$tGhost = $trayMenu.Items.Add("👻 开启防误触穿透（当前：关）")
$tGhost.Add_Click({ Toggle-ClickThrough })
$tMilestone = $trayMenu.Items.Add("👑 开关里程碑头饰（当前：开）")
$tMilestone.Add_Click({ Toggle-Milestone })
$tLaser = $trayMenu.Items.Add("掏出 / 收起激光笔")
$tLaser.Add_Click({ Toggle-LaserMode $false })
$tGift = $trayMenu.Items.Add("拆开小闪电的礼物")
$tGift.Add_Click({ Trigger-ClaimGift })
$tOuting = $trayMenu.Items.Add("放小闪电出门溜达")
$tOuting.Add_Click({ Trigger-Outing })
$tToggle = $trayMenu.Items.Add("显示 / 隐藏小闪电")
$tToggle.Add_Click({
    if ($window.Visibility -eq [System.Windows.Visibility]::Visible) {
        if ($script:laserMode) { Toggle-LaserMode $true }
        $window.Visibility = [System.Windows.Visibility]::Collapsed
    } else {
        $window.Visibility = [System.Windows.Visibility]::Visible
        $window.Activate()
    }
})
$tTop = $trayMenu.Items.Add("切换窗口置顶")
$tTop.Add_Click({ $window.Topmost = -not $window.Topmost })
$trayMenu.Items.Add("-") | Out-Null
$tExit = $trayMenu.Items.Add("退出小闪电桌宠")
$tExit.Add_Click({ $window.Close() })

$tray.ContextMenuStrip = $trayMenu
$tray.Add_MouseClick({
    param($s, $e)
    if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
        if ($window.Visibility -eq [System.Windows.Visibility]::Visible) {
            if ($script:laserMode) { Toggle-LaserMode $true }
            $window.Visibility = [System.Windows.Visibility]::Collapsed
        } else {
            $window.Visibility = [System.Windows.Visibility]::Visible
            $window.Activate()
        }
    }
})

$window.Add_Closed({
    [System.Windows.Media.CompositionTarget]::remove_Rendering($script:renderHandler)
    $uiTimer.Stop()
    $pollTimer.Stop()
    $script:isExiting = $true
    try { $bagWindow.Close() } catch {}
    try { $laserWindow.Close() } catch {}
    $http.Dispose()
    $uploadHttp.Dispose()
    $tray.Visible = $false
    $tray.Dispose()
})

$window.ShowDialog() | Out-Null
