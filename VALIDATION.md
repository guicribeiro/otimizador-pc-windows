# Validação da versão 0.1.1-alpha

## Executado neste ambiente

- Windows PowerShell 5.1: analisador passou para seis arquivos PowerShell.
- PowerShell 7.6: analisador passou para seis arquivos PowerShell.
- WPF: o XAML foi carregado e 26 nomes referenciados pela interface foram encontrados.
- Diário temporário: criação, substituição e leitura passaram.
- Diário inválido: o módulo recusou a leitura e preservou o conteúdo em vez de sobrescrevê-lo.
- Auditoria estática do código PowerShell do aplicativo: não foram encontrados comandos para remover aplicativos Windows, parar processos, desativar serviços, alterar boot ou executar texto remoto.
- Pacote portátil: os arquivos esperados foram conferidos, o ZIP foi extraído e os testes passaram em Windows PowerShell 5.1 e PowerShell 7.
- Integridade do arquivo: o SHA-256 publicado ao lado do ZIP corresponde ao pacote.

## Não executado

- Criação real de ponto de restauração.
- Aplicação e reversão real de mudanças no Windows.
- Testes em VMs Windows 10 e Windows 11.
- Benchmark de FPS em hardware físico.
- Teste visual da janela completa com inventário de uma máquina de referência.

O ambiente não expôs uma VM Windows nem uma ferramenta de virtualização durante esta validação. Nenhuma preferência do computador foi alterada. A versão continua alfa e não deve ser apresentada como homologada.