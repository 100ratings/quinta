# QUINTA

Versão moderna do treinador QUINTA, isolada na pasta \`quinta2/\` do mesmo repositório

## Acesso

Se o GitHub Pages estiver publicado a partir de \`main\` e da raiz do repositório:

https://100ratings.github.io/quinta/quinta2/

O aplicativo original continua em \`/quinta/\`

## Treinamento adaptativo pessoal, v2.1.0

- Aprende separadamente nos modos Fast Tap e Tradicional
- Depois de 8 respostas corretas, estima o ritmo pessoal usando a mediana das 48 respostas corretas mais recentes
- Respostas erradas aumentam sempre a dificuldade do número e da categoria, independentemente do tempo
- Acertos mais lentos que o ritmo habitual aumentam a dificuldade, enquanto acertos confortáveis diminuem
- Números difíceis são agendados para revisão após alguns outros exercícios, com uma probabilidade máxima de 38% para revisões disponíveis, preservando variedade
- Categorias Basic/Bounce + Esquerda/Direita recebem peso conforme dificuldades observadas
- Não depende dos antigos limiares fixos de 3 e 5 segundos
- Quando a voz do número é utilizada, o cronômetro começa ao fim da fala, com limite de segurança para navegadores que não disparam os eventos de voz
- A cada 100 acertos acumulados, interrompe o avanço e pergunta se deseja continuar ou encerrar por agora, sem reiniciar os acertos
- Dados do novo aprendizado ficam no armazenamento existente do QUINTA, mantendo os contadores e demais preferências

## Abertura mais rápida e visualmente consistente, v2.2.10

Análise do novo vídeo: após a primeira renderização do QUINTA, os botões permaneceram na mesma posição nos quadros comparados, então não foi necessário alterar novamente o CSS, o movimento remanescente está concentrado na abertura e na transição do iOS

- O HTML executa um pequeno script local, antes dos arquivos JavaScript carregados com `defer`, para restaurar de imediato o último número válido, as estatísticas e o modo de treinamento
- A restauração antecipa a apresentação visual para reduzir alterações de conteúdo na primeira renderização
- O fluxo completo do QUINTA continua responsável pela validação, sorteio, áudio e cronômetro, sem alterar as regras do jogo
- O carregamento do IndexedDB e a preparação dos 102 MP3s do Humberto são iniciados após o primeiro quadro, priorizando o desenho da interface
- O cronômetro passa a atualizar o texto 10 vezes por segundo, suficiente para mostrar décimos, em vez de processar o DOM a cada frame
- O último número permanece em `quinta2_last_number_v1`; os contadores e a lógica adaptativa continuam em `quinta2_settings_v1`
- CSS, tamanhos dos botões, sistema de cache busting e política de atualizações permanecem os mesmos
- Nenhum código web controla a animação nativa do iOS ao abrir o aplicativo, portanto uma leve transição visual pode persistir
- A reprodução de áudio não foi removida nem reconfigurada, e o pacote importado permanece salvo no aparelho

## Restaurar o número na abertura, v2.2.9

Ao abrir o QUINTA, o número anterior é restaurado para reduzir a diferença entre a captura de tela que o iOS exibe durante a animação de abertura e a interface carregada pelo navegador

- Sempre que um número é apresentado, seu valor é salvo no `localStorage` sob a chave independente `quinta2_last_number_v1`
- Ao iniciar uma **nova sessão**, o app valida o número salvo e o reutiliza se estiver dentro do intervalo configurado
- Na primeira utilização, ou se não houver número válido no intervalo atual, sorteia normalmente
- O número restaurado é mostrado e pronunciado com o mecanismo de voz configurado, o cronômetro é reiniciado para uma nova resposta
- Restaurar um número **não aumenta nem reduz** acertos, erros ou dados do aprendizado adaptativo
- O botão **Novo número** e o avanço automático após uma resposta correta continuam sorteando números diferentes normalmente
- Nenhuma alteração no CSS, no layout, nos MP3s, nos controles ou no sistema de atualizações
- A animação de abertura é controlada pelo iOS, portanto a restauração reduz a troca de conteúdo, mas não garante eliminar qualquer movimento do sistema

## Cartão sem deslocamento na abertura, v2.2.8

Correção fundamentada na análise quadro a quadro do vídeo de abertura da PWA no iPhone: entre dois quadros consecutivos, os botões variaram cerca de 10px de posição, o feedback 14px e as estatísticas 22px, embora a altura dos botões permanecesse estável

A causa estava na combinação de altura de tela rígida (`100lvh`), cartão esticável (`flex: 1 0 auto`) e distribuição vertical `justify-content: space-between`, que mudava o espaçamento entre os blocos durante a estabilização da viewport do iOS

- `.app` deixa de ter altura fixa baseada em `vh/lvh/dvh`, permitindo altura natural do conteúdo
- `.card` deixa de se esticar com flex e usa `justify-content: flex-start`, mantendo os blocos ancorados
- Botões Esquerda/Direita preservam o tamanho grande, com altura proporcional à **largura** da tela: `clamp(128px, 42vw, 185px)`
- Feedback também baseado na largura: `clamp(90px, 25vw, 115px)`
- Elimina dependência vertical que causava mudanças de posição ao mostrar ou ocultar barras do iOS
- Caso a tela fique pequena, permite rolagem normal em vez de comprimir ou deslocar controles
- Não modifica o JavaScript do treinamento além da constante da versão, preservando voz Humberto, estatísticas e atualizações

## Altura estável ao puxar a tela, v2.2.7

O problema visual ocorria quando o gesto de puxar para baixo fazia o Safari/iOS recalcular a altura dinâmica do viewport, alterando a distribuição vertical do cartão de treinamento

- O contêiner da tela de treino passa a usar `100lvh` (large viewport) desde a primeira renderização, em vez de `100dvh` (dynamic viewport), com fallback `100vh`
- Isso reserva desde o início a área expandida que antes surgia depois do gesto, sem depender de eventos de rolagem
- Os botões Esquerda e Direita mantêm o tamanho grande (`clamp(128px, 20lvh, 185px)`) e não crescem por flexbox
- A área de feedback também utiliza referência `lvh`, evitando mudanças quando as barras do navegador aparecem ou desaparecem
- `overscroll-behavior-y` evita efeitos de rolagem elástica/atualização por puxar quando o Safari oferece suporte
- Permanece possível rolar o conteúdo quando não cabe na tela, especialmente em iPhones menores ou com texto ampliado
- Não altera as funções do treinamento, vozes, estatísticas, importação dos MP3s ou atualizações automáticas

## Ajuste dos botões de direção, v2.2.6

Referência visual: imagem enviada com o layout desejado à direita

- Os botões **Esquerda** e **Direita** começam maiores, sem aumento posterior
- Altura responsiva estável pelo `svh`: `clamp(128px, 20svh, 185px)` em iPhones comuns
- Em telas de até 760px de altura: `clamp(108px, 17svh, 135px)`, evitando cortes
- Painel não cresce por `flex` durante ou após a abertura
- Feedback ligeiramente mais compacto e pequenas correções de espaços verticais para priorizar os botões
- Sem alteração na lógica do treino, no áudio Humberto, nos dados locais ou na interface de atualizações

## Botões sem salto de altura, v2.2.5

O painel Fast Tap agora nasce com a altura maior, estável desde a primeira renderização no iPhone

- Eliminado o crescimento flexível de `#fastPanel` durante a estabilização do viewport
- Altura visual fixa por resolução com `clamp(118px, 18svh, 160px)`, usando `svh` para não acompanhar a barra dinâmica do Safari
- Os botões **Esquerda** e **Direita** ocupam 100% dessa área desde o início
- Telas menores continuam usando valores proporcionais, evitando cortes desnecessários
- Não altera regras, respostas, cronômetros, áudio Azure, configurações nem contadores

## Padrão de atualizações, v2.2.4

Este padrão serve de referência para os futuros apps

- Cada versão publicada atualiza simultaneamente o arquivo `version.json`, a constante `VERSION` e os parâmetros `?v=x.y.z` dos arquivos JS, CSS e ícones
- Quando uma sessão nova do aplicativo é iniciada, consulta `version.json` com `cache: "no-store"` e um parâmetro de timestamp
- Se existir uma versão mais recente na abertura inicial, recarrega automaticamente com `?v=x.y.z&t=timestamp`
- **Não faz verificações periódicas**, nem verifica ao sair do segundo plano ou retornar ao app
- Em **Configurações > Atualizações**, mostra a versão instalada, o status **Atualizado / Nova versão disponível**, o botão **Verificar** e o botão **Atualizar aplicativo**
- O botão **Verificar** consulta o servidor na hora, sem recarregar automaticamente, apenas atualiza o status e habilita o botão quando há versão nova
- **Atualizar aplicativo** recarrega a página apenas por ação explícita do usuário
- Possui proteção contra loops de redirecionamento quando o GitHub Pages ainda entrega código anterior
- Preserva preferências e estatísticas no `localStorage` e áudios já importados no IndexedDB

**Observação iOS/PWA:** reabrir uma sessão que permaneceu suspensa na memória não é o mesmo que iniciar uma nova sessão, nesse caso não há checagem automática, exatamente para não interromper o uso, a opção **Verificar** permanece disponível

## Silêncios do Azure e início de voz, v2.2.3

O ZIP original gerado pelo Azure contém até ~150 ms de silêncio no início e tipicamente de 0,85 a 1,45 segundo no fim de cada gravação

O QUINTA agora analisa o áudio decodificado, descarta automaticamente os silêncios externos com margem de segurança, e encerra a reprodução após a palavra, permitindo que o cronômetro comece no fim efetivo da fala

A preparação do canal de saída acontece quando o usuário toca ou pressiona uma tecla, para reduzir a inicialização tardia do áudio no iPhone

Os áudios já importados continuam válidos, não sendo necessário substituir o pacote para usar esse comportamento com Web Audio

Para casos em que o iOS recorra ao reprodutor MP3 tradicional, também existe um ZIP separado de MP3s otimizados, sem os longos silêncios, que pode ser importado na mesma área de configurações

## Reprodução rápida, v2.2.2

Ao abrir o QUINTA, as 102 gravações previamente importadas são decodificadas em memória, em segundo plano, usando Web Audio

Quando o número aparece, a reprodução das gravações já preparadas começa no mesmo fluxo de atualização visual, sem criar um novo tocador de MP3 a cada resposta

- Não é necessário importar novamente o pacote de MP3s já salvo no IndexedDB
- O primeiro número pode usar o reprodutor anterior enquanto as gravações são preparadas
- Quando Web Audio não está disponível, usa a reprodução MP3 anterior e, em caso de falha, a voz nativa
- No iOS, é necessário ao menos um gesto para habilitar a reprodução, devido às restrições do Safari
- Não altera o momento em que o cronômetro inicia, que continua após a fala
- Não altera o intervalo de 350 ms do Fast Tap nem as estatísticas

## Voz Humberto do Azure, v2.2.0

A voz gravada é carregada localmente no navegador sem usar chave de API ou fazer solicitações ao Azure durante o treinamento

1. Gere e salve o ZIP com os números de 1 a 100, `errou.mp3` e `mensagem_100_acertos.mp3`
2. No QUINTA, abra **Configurações > Voz > Pacote de áudios Humberto**
3. Selecione o arquivo ZIP, a importação é feita uma única vez por dispositivo
4. O app armazena os arquivos MP3 no IndexedDB e passa a usar a opção **Azure Humberto (MP3)**

- Usa MP3s para números de 1 a 100, erros e a mensagem dos 100 acertos
- Números personalizados acima de 100 continuam funcionando com a voz nativa do dispositivo
- Permite alternar entre Azure Humberto, voz nativa e treinamento silencioso
- O cronômetro do número começa após a reprodução, com alternativa de segurança quando não há áudio
- Arquivos são locais a cada aparelho/navegador e podem ser removidos em Configurações
- A chave do Azure nunca é necessária no QUINTA
- O ZIP precisa conter os MP3s na raiz, no formato ZIP sem compressão (Stored)
- Safari/iOS pode bloquear o áudio inicial antes de um gesto, toque em **Novo número** para habilitar a reprodução
- O repositório contém o importador, não os MP3s privados, cada dispositivo precisa receber o ZIP uma vez

## Funcionalidades

- Interface responsiva monocromática, pensada primeiro para celular
- Fast Tap, toque no primeiro ou quinto objeto, ou use os botões Esquerda e Direita
- Modo Tradicional com Basic e Bounce
- Force fixo no segundo objeto da esquerda
- Português e inglês automáticos por idioma do dispositivo, com alteração manual
- Treinamento adaptativo pessoal por erros, tempo relativo, categorias e números individuais
- Voz sintetizada para números e erros, com seleção da voz do navegador
- Consulta de regras para qualquer inteiro positivo
- Atalhos, ajuda, estatísticas, marcos de 100 acertos
- Armazenamento próprio \`quinta2_settings_v1\`, sem afetar dados da versão original

## Tempos e regras

- Acerto no Fast Tap: próximo número em 350 ms
- Acerto no Tradicional: próximo número em 500 ms
- Erro: mostra o resultado e aguarda Novo número
- Número par: Basic
- Número ímpar: Bounce, usar N + 1 para a regra do lado
- Começar na esquerda quando o valor considerado for 0 ou 2 (mod 8), caso contrário começar na direita

## Atualização e cache busting

A versão local é comparada com \`version.json\` por requisição sem cache ao abrir, ao voltar para o aplicativo e a cada 60 segundos

O botão **Atualizar aplicativo** só fica habilitado se \`version.json\` indicar uma versão superior à instalada

Para lançar uma atualização futura, incrementar consistentemente **todos** os seguintes valores:

1. \`VERSION\` em \`app.js\`
2. Parâmetros \`?v=...\` de \`styles.css\` e \`app.js\` em \`index.html\`
3. Campo \`version\` em \`version.json\`

Publicar \`version.json\` por último para que usuários não recebam uma indicação de atualização antes dos novos arquivos estarem disponíveis

O botão atualiza a URL da página com parâmetros \`v\` e \`t\`, forçando um novo endereço de solicitação para o HTML e, com o número novo nos links, para os recursos

Não há Service Worker nesta versão

## Arquivos

- \`index.html\`: estrutura da interface
- \`styles.css\`: visual responsivo
- \`app.js\`: métodos, treinamento, tradução, voz e atualizações
- \`version.json\`: controle de versões
- \`site.webmanifest\`: instalação como aplicativo

## Integridade

O \`index.html\` original da raiz não é modificado
