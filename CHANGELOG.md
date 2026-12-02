# Histórico de mudanças

## 0.1.1-alpha — em validação

- Grava a sessão no histórico antes de solicitar um ponto de restauração.
- Registra cancelamento, falha de preparação e conflito ocorrido antes da aplicação.
- Confere novamente o estado das opções depois da etapa do ponto.
- Abre em modo de diagnóstico se o histórico estiver ilegível, preserva o arquivo e bloqueia aplicar/desfazer.
- Remove a criação duplicada do botão de Restauração do Sistema.
- Mostra erros do botão de desfazer em uma mensagem legível.
- Atualiza o README com uso portátil, privacidade, suporte do Windows 10 e estado alfa.
- Escolhe a licença MIT para o código original deste projeto.
- Publica o código-fonte como alfa pública sem Release instalável.
- Corrige o caminho dos resultados de inventário e remove definições duplicadas que se sobrepunham.
- Atualiza o botão Desfazer ao selecionar uma sessão diferente.
- Salva scripts PowerShell em UTF-8 com BOM para manter acentos no Windows PowerShell 5.1.

## 0.1.0-alpha

- Primeira versão local com interface WPF, inventário, perfis, histórico inicial, reversão das opções compatíveis e importação de CSV.