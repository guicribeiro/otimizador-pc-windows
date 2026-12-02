# Testes locais

Execute em Windows PowerShell 5.1:

    powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Validate-Static.ps1

O script verifica a sintaxe, carrega o XAML e exercita leitura/gravação do diário em uma pasta temporária. Ele não altera configurações do Windows, não cria ponto de restauração e não mede FPS. O ciclo real de aplicação e reversão precisa de uma VM descartável Windows 10 e outra Windows 11.