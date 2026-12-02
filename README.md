# Otimizador PC

Aplicativo portátil em PowerShell para diagnosticar o computador e revisar ajustes reversíveis voltados a jogos e ao uso diário no Windows 10 e 11.

**Versão:** 0.1.1-alpha  
**Estado:** pré-lançamento alfa público como código-fonte. Ainda não há Release executável; os testes de recuperação em VMs Windows 10/11 estão pendentes.

## Iniciar

1. Extraia a pasta do pacote para um local fácil de encontrar.
2. Abra Iniciar.bat.
3. Escolha um perfil e crie uma prévia antes de aplicar qualquer ajuste.

Para abrir pelo terminal, entre na pasta extraída e execute:

    powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File .\Iniciar.ps1

O parâmetro de política vale somente para o processo iniciado; o script não altera a política global do Windows. Abra como usuário normal. Não é necessário iniciar o aplicativo inteiro como administrador.

## Modos

- **Desktop leve:** revisão das animações e dos programas de inicialização, além de diagnóstico.
- **Desempenho em jogos:** revisão de energia, captura, armazenamento e ações elegíveis.
- **Máximo para PC fraco:** diagnóstico de CPU, memória, vídeo e armazenamento, com as opções elegíveis sujeitas à prévia.

Os nomes dos perfis não garantem aumento de FPS. O resultado depende do jogo, do hardware, dos drivers, das temperaturas e do gargalo encontrado.

## Recursos desta versão

- Inventário de Windows, computador, processador, memória, placa de vídeo, volumes, monitores, dispositivos, inicialização e energia.
- Leitura por categorias: se um provedor não responder, as demais categorias podem continuar.
- Prévia com valor atual, valor pretendido, escopo e efeito.
- Ajuste reversível das animações da área de trabalho do usuário.
- Seleção opcional de um plano de energia que já existe, guardando o plano ativo para desfazer.
- Histórico local da sessão e conferência de conflitos antes da reversão.
- Solicitação e conferência de ponto de restauração antes de aplicar uma alteração. Se o Windows não confirmar um ponto novo, o aplicativo mostra um ponto existente para escolha ou bloqueia a aplicação.
- Importação local de CSV de benchmark para resumir FPS médio, 1% low e tempos de quadro.
- Atalhos para as páginas nativas de Proteção do Sistema e configurações do Windows.

## Antes de aplicar

Confira cada item da prévia e o que ele pode afetar. O aplicativo grava o estado anterior no histórico antes de alterar as preferências. Se o estado mudar depois por outra ferramenta ou pelo próprio Windows, a reversão informa o conflito e preserva o valor encontrado.

Um ponto de restauração é uma função do Windows: pode estar desativado, indisponível ou ser removido pelo sistema. Ele não substitui backup dos arquivos pessoais. A opção Desfazer do aplicativo trata somente os ajustes registrados pelo próprio Otimizador PC.

Não desative o Defender, o firewall, as atualizações, VBS/HVCI, Secure Boot, áudio, rede, Bluetooth, drivers ou serviços do Windows para perseguir um ganho de FPS. Esta versão não executa essas mudanças, não faz overclock, não limpa o Registro e não encerra processos em lote.

## Instalação e atualização

Esta versão é portátil: não cria serviço, tarefa agendada ou entrada de inicialização.

Para baixar o código-fonte, abra o [repositório no GitHub](https://github.com/guicribeiro/otimizador-pc-windows), selecione **Code > Download ZIP**, extraia a pasta e abra Iniciar.bat. O comando PowerShell acima também inicia o app após a extração. Esta é uma alfa pública para revisão; ainda não há instalador, Release executável ou comando de instalação por URL.

A futura Release será publicada depois dos testes de recuperação em VMs Windows 10/11. Ela incluirá um ZIP portátil e SHA-256. Um bootstrap PowerShell versionado só será adicionado após validação do download e da conferência de integridade. Não haverá atualização silenciosa.

Para remover o aplicativo, feche-o e apague a pasta extraída. O histórico é separado e fica em:

    %LOCALAPPDATA%\OtimizadorPC\history.json

Esse histórico contém os estados necessários para desfazer as sessões. Faça uma cópia antes de removê-lo. Apague a pasta de dados somente se quiser remover também o histórico.

## Dados e privacidade

O inventário, o histórico e os CSVs de benchmark são processados localmente. O aplicativo não envia peças, arquivos de benchmark ou resultados de desempenho para a internet. A conexão só será usada pelo futuro bootstrap para baixar uma versão oficial, quando ele for disponibilizado.

## Requisitos e compatibilidade

- Windows 10 ou Windows 11 de 64 bits.
- Windows PowerShell 5.1 e componentes WPF que acompanham o Windows.
- Algumas leituras dependem dos provedores CIM/WMI e das permissões disponíveis no computador.
- A criação de ponto de restauração pode exigir confirmação UAC e Proteção do Sistema habilitada.

Windows 10 22H2 Home/Pro encerrou o suporte regular em 14 de outubro de 2025. Compatibilidade do aplicativo não significa que o Windows continuará recebendo suporte ou atualizações de segurança. A ferramenta não substitui as atualizações do sistema.

## Estado de validação

A versão atual é uma alfa local. Os resultados conhecidos e os testes pendentes estão em VALIDATION.md. A sintaxe PowerShell, o carregamento do XAML e operações isoladas do diário passam nos testes locais. A criação real de ponto de restauração e os ciclos de aplicar, reiniciar e desfazer ainda precisam de testes em máquinas virtuais Windows 10 e 11. Não há matriz de builds homologadas nem alegações de ganho de FPS.

## Estrutura

- Iniciar.bat e Iniciar.ps1: inicializadores.
- src/MainWindow.xaml e src/MainWindow.ps1: interface e fluxo.
- src/Optimizer.Core.psm1: inventário, ajustes e diário local.
- src/Inventory.Worker.ps1: coleta de inventário em segundo plano.
- src/RestorePoint.Worker.ps1: solicitação e confirmação do ponto de restauração.
## Licença

O código original deste projeto é distribuído sob a licença MIT. O código não incorpora rotinas dos repositórios de referência.
