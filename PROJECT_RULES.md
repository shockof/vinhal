# Videira: regras definidas pelo usuário

Atualizado em 29/11/2026.

- Pastor Supervisor é administrador geral da organização, equivalente ao Master nas áreas de gestão, exceto edição/publicação do site (CMS exclusivo do Master). Pode cadastrar e editar membros e liderança e criar líderes, discipuladores, obreiros, pastores de rede e de prédio.
- Pastores de rede: membros, líderes, discipuladores e acompanhamento somente na rede/igreja vinculada. Pr Vitor Mendes (`prvitormendes`) administra Jovens de todas as igrejas.
- Obreiros e pastores de prédio: membros e líderes da própria igreja; para contas vinculadas a Kids, preservar a restrição da rede Kids específica. Geovana e Janete não podem editar liderança de outras redes Kids ou de Adultos/Jovens.
- Pastora Supervisora Kids (Alessandra): redes Kids de todas as igrejas. Discipuladoras Kids editam líderes vinculados à sua rede Kids. Discipuladores regulares: próprio discipulado.
- Dizimista: leitura conforme o escopo normal; alteração exclusiva de Master, Pastor Supervisor e da conta exata do Pr Vitor Mendes. Aplicar a regra em toda gravação, incluindo chamadas diretas ao banco.
- Visitante torna-se membro da célula na 4ª presença registrada em chamada da célula. Membro da igreja exige categoria Membro da célula, pelo menos 4 presenças registradas em culto, Encontro com Deus = Sim e batismo = Sim. Batismo/encontro isolados nunca promovem visitante. Manter Visitante/Membro como enum interno e derivar o rótulo de igreja pelos requisitos.
- Chamada da célula: somente células em que a conta está cadastrada como líder, qualquer que seja a função. Relatórios e acompanhamento têm permissões separadas.
- Presença no culto: Master pode testar em todas as células da organização; demais regras de discipulado/líder substituto preservadas. Não salvar presenças de teste em produção.

Esta documentação registra preferências/requisitos do usuário; não substitui validações de autorização do servidor.

- Célula Institucional: exclusiva de rede Kids, escolhida em Situação da célula. Sem cadastros individuais; chamada por número inteiro de crianças presentes. Relatórios somam quantidades por encontro, sem inventar pessoas, faltas ou frequência individual. Não converter células com membros/chamadas existentes para preservar histórico.

- Duplicidade: ao salvar membros/visitantes ou contas de liderança, bloquear telefone normalizado + data de nascimento iguais dentro da organização, mesmo com nomes diferentes. Desconsiderar máscara e DDI 55. Preservar vínculo explícito membro–conta de liderança como uma pessoa; não excluir duplicados antigos automaticamente. Dados incompletos não comprovam duplicidade.

- Relatório de alterações: exclusivo de Master (inclusive consulta no servidor), com histórico por usuário e comparação antes/depois a partir da ativação. Registros antigos não têm valores anteriores e não devem ser apresentados como se tivessem. Exibir possíveis duplicados na mesma aba, com revisão e exclusão recuperável apenas por decisão do Master; não excluir automaticamente. Nunca guardar senhas ou conteúdo das fotos no histórico.
