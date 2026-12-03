Dalaran Sharp upload helper
===========================
What it does: when an officer logs out of the game (or reloads), the addon writes the guild's
export into its saved data. This helper notices the change and sends it to the Guild Hub sheet,
so nobody has to copy and paste.

Set up once, on the computer that stays on:
 1. In the sheet: Guild Hub menu > Make an upload key for the desktop helper. Copy the key.
 2. Extensions > Apps Script > Deploy > New deployment > Web app.
    Execute as: Me     Who has access: Anyone      then Deploy, and copy the Web app URL.
    (This is a second deployment. Your normal Hub link keeps working as it is.)
 3. Right-click DSAUpload.ps1 > Run with PowerShell. Paste the URL and the key when asked.
 4. To start it by itself at every sign-in, open PowerShell in this folder and run:
      powershell -ExecutionPolicy Bypass -File DSAUpload.ps1 -Install

A log is kept in  %APPDATA%\DSAUpload\helper.log
Only officers produce an export; ordinary members' game data is never uploaded.
