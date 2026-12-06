'use strict';
(()=>{
const cfg=window.VIDEIRA_CONFIG,$=s=>document.querySelector(s),esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const roles={master:'Master',supervisor:'Pastor Supervisor',supervisora_kids:'Pastora Supervisora',predio:'Pastor de Prédio',pastor:'Pastor de Rede',obreiro:'Obreiro',discipulador:'Discipulador',lider:'Líder de célula'};
let session=null,db=null,view='overview',edit=null,busy=false,accountRoleFilter='',accountChurchFilter='',ownProfile=null;
let metricKind,metricFilter;
let identityPhotoState=null;
function readManagementRoute(){
 const query=new URLSearchParams(location.search);
 metricKind=query.get('metric');
 view=['cells','members','frequency','visitors'].includes(metricKind)?'metric':(query.get('painel')||'overview');
 metricFilter=Object.fromEntries(['from','to','church'].map(key=>[key,query.get(key)||'']));
 edit=null;
}
readManagementRoute();
let memberSearch='',accountSearch='';
let memberForLeaderAccess=null;
const normalizeSearch=value=>String(value??'').normalize('NFD').replace(/\p{M}/gu,'').toLowerCase().trim();
const discipleshipRoles=new Set(['master','discipulador','pastor','predio','obreiro','supervisor','supervisora_kids']);
const names={audit:'Relatório de alterações',worship:'Presença no culto',discipleship:'Acompanhamento do discipulado',overview:'Visão geral',profile:'Meu perfil',church:'Igrejas',network:'Redes',cell:'Células',person:'Membros e visitantes',meeting:'Presenças',reports:'Relatórios',site:'Editar site',accounts:'Contas e liderança'};
const cellEditorRoles=new Set(['master','supervisor','predio']);
const memberTransferRoles=new Set(['master','supervisor','pastor','obreiro','predio','supervisora_kids']);
const list={church:'churches',network:'networks',cell:'cells',person:'people'};
const label=(items,id,field='name')=>items.find(x=>x.id===id)?.[field]||'—';
const field=(name,title,value='',type='text',extra='')=>`<label>${title}<input name="${name}" type="${type}" value="${esc(value)}" ${extra}></label>`;
const select=(name,title,items,value='',key='name',optional=false)=>`<label>${title}<select name="${name}" ${optional?'':'required'}>${optional?'<option value="">'+esc(typeof optional==='string'?optional:'A definir')+'</option>':'<option value="">Selecione</option>'}${items.map(x=>`<option value="${esc(x.id)}" ${x.id===value?'selected':''}>${esc(typeof key==='function'?key(x):x[key])}</option>`).join('')}</select></label>`;
const status=(message,error=false)=>{const el=$('#status')||$('#message');if(el){el.style.removeProperty('color');el.textContent=message;el.classList.toggle('error',error)}};
function showDuplicateNotice(message){
 let dialog=document.querySelector('#duplicateRegistrationNotice');
 if(!dialog){
  dialog=document.createElement('dialog');
  dialog.id='duplicateRegistrationNotice';
  dialog.className='duplicate-registration-notice';
  dialog.setAttribute('aria-labelledby','duplicateNoticeTitle');
  dialog.setAttribute('aria-describedby','duplicateNoticeMessage');
  dialog.innerHTML='<h2 id="duplicateNoticeTitle">Cadastro já existente</h2><p id="duplicateNoticeMessage"></p><div class="duplicate-notice-actions"><button type="button" autofocus>Entendi</button></div>';
  dialog.querySelector('button').onclick=()=>dialog.close();
  dialog.addEventListener('close',()=>dialog.remove());
  document.body.append(dialog);
 }
 dialog.querySelector('p').textContent=String(message).replace(/^Dados já cadastrados[.:]?\s*/i,'');
 if(!dialog.open)dialog.showModal();
}
const sessionKey='videira:gestao:session:v1';
let sessionStore=null;
let refreshPending=null;

function readSession(store){
 try{
  const saved=JSON.parse(store.getItem(sessionKey));
  return saved?.access_token&&saved?.refresh_token?saved:null;
 }catch{return null}
}

function storeSession(value){
 session=value;
 try{sessionStore?.setItem(sessionKey,JSON.stringify(value))}catch{}
}

const avatarRequests = new Map();
function cachedAvatar(key, load) {
 const now = Date.now();
 const cached = avatarRequests.get(key);
 if (cached && cached.expires > now) return cached.result;
 if (avatarRequests.size >= 120) avatarRequests.delete(avatarRequests.keys().next().value);
 const entry = {expires:now + 60000};
 entry.result = load().catch(error => {
  if (avatarRequests.get(key) === entry) avatarRequests.delete(key);
  throw error;
 });
 avatarRequests.set(key,entry);
 return entry.result;
}

function clearSession(){
 avatarRequests.clear();
 session=null;
 db=null;
 ownProfile=null;
 identityPhotoState=null;
 for(const store of [sessionStorage,localStorage]){
  try{store.removeItem(sessionKey)}catch{}
 }
}

async function request(action,data,token){
 if(action==='leadership_photo')return window.VideiraLeadershipPhoto.request(token,data.id,data.photo);
 const controller=new AbortController();
 const timer=setTimeout(()=>controller.abort(),30000);
 try{
  const rpc={master_change_report:'videira_master_change_report',leader_account:'videira_leader_account',leader_edit_scope:'videira_leader_edit_scope',account_creation_scope:'videira_account_creation_scope',worship:'videira_worship',youth_report_scope:'videira_youth_report_scope',discipleship_scope:'videira_discipleship_scope',registration_trash:'videira_registration_trash',registration_archive:'videira_registration_archive',enroll_regular_leader:'videira_regular_leader_enroll',account_get:'videira_account_card',account_save:'videira_account_card',discipleship_person_field:'videira_discipleship_person_field',report_courses:'videira_report_courses',discipleship:'videira_discipleship',link_existing_leader:'videira_link_existing_leader',
   member_leader_links:'videira_member_leader_links',member_leadership_avatar:'videira_member_leadership_avatar',person_photo:'videira_portal'}[action];
  const payload=rpc==='videira_account_card'?{p_action:action==='account_get'?'get':'save',p_data:data}:action==='person_photo'?{p_action:action,p_data:data}:rpc?(data||{}):action==='login'?{action,...data}:{action,data};
  const response=await fetch(rpc?cfg.url+'/rest/v1/rpc/'+rpc:cfg.gateway,{
   method:'POST',
   headers:{'Content-Type':'application/json',apikey:cfg.publicKey,
    Authorization:'Bearer '+(rpc?token:cfg.publicKey),
    ...(rpc?{}:{'X-Videira-Session':token||''})},
   body:JSON.stringify(payload),
   signal:controller.signal
  });
  const result=await response.json();
  if(!response.ok){
   const failure=Error(result.error||(rpc&&result.message)||'Não foi possível concluir esta operação.');
   failure.status=response.status;
   if(action==='create_account'&&response.status>=500)failure.uncertain=true;
   throw failure;
  }
  return result;
 }catch(error){
  if(error.name==='AbortError'){
   const failure=Error('O servidor demorou para responder. Confira a conexão e tente novamente.');
   if(action==='create_account')failure.uncertain=true;
   throw failure;
  }
  if(action==='create_account'&&error instanceof TypeError)error.uncertain=true;
  throw error;
 }finally{clearTimeout(timer)}
}

function saveTokens(tokens){
 storeSession({...tokens,local_id:session?.local_id||crypto.randomUUID(),expires_at:Date.now()+Number(tokens.expires_in||3600)*1000});
}

async function refreshSession(previousToken){
 if(refreshPending)return refreshPending;
 const localId=session?.local_id;
 const refresh=async()=>{
  if(sessionStore===localStorage){
   const latest=readSession(localStorage);
   if(!latest||latest.local_id!==localId)throw Object.assign(Error('Sessão encerrada. Entre novamente.'),{status:401});
   session=latest;
  }
  if(session?.access_token!==previousToken&&session?.expires_at>Date.now()+30000)return;
  const tokens=await request('refresh',{refresh_token:session?.refresh_token});
  if(sessionStore===localStorage&&readSession(localStorage)?.local_id!==localId)
   throw Object.assign(Error('Sessão encerrada. Entre novamente.'),{status:401});
  saveTokens(tokens);
 };
 refreshPending=(sessionStore===localStorage&&navigator.locks
  ?navigator.locks.request(sessionKey,refresh):refresh()).finally(()=>{refreshPending=null});
 return refreshPending;
}

async function call(action,data){
 if(action==='login')return request(action,data);
 try{
  if(session?.expires_at<=Date.now()+30000)await refreshSession(session.access_token);
  const token=session?.access_token;
  try{return await request(action,data,token)}catch(error){
   if(error.status!==401||!session?.refresh_token)throw error;
   await refreshSession(token);
   return await request(action,data,session.access_token);
  }
 }catch(error){
  if(/^Dados já cadastrados\b/i.test(error.message||''))showDuplicateNotice(error.message);
  if(error.status===401){
   const current=readSession(sessionStore);
   if(!current||current.local_id===session?.local_id)clearSession();
   if($('#logout'))location.reload();
  }
  throw error;
 }
}

async function reload(){identityPhotoState=null;db=await call('load');if(!db?.profile?.active)throw Error('Conta sem acesso ativo.');try{ownProfile=await call('profile_get')}catch{ownProfile=null}try{db.worship_scope=await call('worship',{p_action:'scope',p_data:{}})}catch{db.worship_scope=null}try{db.account_creation=await call('account_creation_scope');if(db.account_creation){for(const key of ['churches','networks','profiles'])db[key]=[...new Map([...db[key],...db.account_creation[key]].map(item=>[item.id,item])).values()]}}catch{db.account_creation=null}try{db.leader_edit=await call('leader_edit_scope');db.profiles=[...new Map([...db.profiles,...db.leader_edit.profiles].map(p=>[p.id,p])).values()]}catch{db.leader_edit=null}}
function table(headers,rows){return rows.length?`<div class="table-scroll"><table><thead><tr>${headers.map(x=>`<th>${esc(x)}</th>`).join('')}</tr></thead><tbody>${rows.map(row=>`<tr>${row.map(x=>`<td>${x}</td>`).join('')}</tr>`).join('')}</tbody></table></div>`:'<div class="empty">Nenhum cadastro neste escopo.</div>'}
function metric(n,title){return `<article class="card"><strong>${n}</strong><span>${title}</span></article>`}
function overview(){return window.VideiraDashboard.overview(db)}
function memberCellField(id){
 const current=db.cells.find(c=>c.id===id),unassigned=current?.address_details?.unassigned;
 const buckets=db.cells.filter(c=>c.address_details?.unassigned);
 return `<input type="hidden" name="cell_id" value="${esc(id||'')}"><label>Célula<select name="cell_choice" required><option value="__none__" ${unassigned?'selected':''}>Sem Célula</option><option value="" ${!id?'selected':''}>Selecione uma célula</option>${db.cells.filter(c=>!c.is_institutional&&!c.address_details?.unassigned).map(c=>`<option value="${esc(c.id)}" ${c.id===id?'selected':''}>${esc(c.name)}</option>`).join('')}</select></label><div class="wide gridform" data-unassigned-fields ${unassigned?'':'hidden'}>${select('unassigned_church','Igreja',db.churches.filter(ch=>buckets.some(c=>c.church_id===ch.id)),unassigned?current.church_id:'')}${select('unassigned_network','Rede',[], '')}</div>`;
}
function bindMemberCell(form){
 const choice=form.elements.cell_choice;if(!choice)return;
 const area=form.querySelector('[data-unassigned-fields]'),church=form.elements.unassigned_church,network=form.elements.unassigned_network;
 const original=db.cells.find(c=>c.id===form.elements.cell_id.value);
 const update=()=>{const none=choice.value==='__none__';const category=form.elements.category;if(category){const previous=category.value;category.innerHTML=none?'<option value="Membro">Membro da igreja</option>':'<option value="Visitante">Visitante</option><option value="Membro">Membro da célula</option>';category.value=none?'Membro':previous;}area.hidden=!none;church.disabled=network.disabled=!none;church.required=network.required=none;form.elements.cell_id.value=none?(db.cells.find(c=>c.address_details?.unassigned&&c.church_id===church.value&&c.network_id===network.value)?.id||''):choice.value;};
 const networks=()=>{const old=network.value;network.innerHTML='<option value="">Selecione</option>'+db.networks.filter(n=>n.church_id===church.value&&db.cells.some(c=>c.address_details?.unassigned&&c.network_id===n.id)).map(n=>`<option value="${esc(n.id)}">${esc(n.name)}</option>`).join('');network.value=old||original?.network_id||'';update();};
 choice.onchange=update;church.onchange=networks;network.onchange=update;networks();
}
function entityForm(contextView=view,contextEdit=edit){const view=contextView,edit=contextEdit;const item=edit?db[list[view]].find(x=>x.id===edit):{};if(view==='person'&&!edit&&!db.cells.some(c=>!c.is_institutional))return '<article class="panel"><p>Células institucionais fazem chamada por quantidade de crianças, sem cadastro individual de membros.</p></article>';if(!item||(view==='person'&&item.leadership_member))return '';let fields='';
 if(view==='church')fields=field('name','Nome da igreja',item.name,'text','required maxlength="180"')+field('municipality','Município',item.municipality,'text','required maxlength="180"');
 if(view==='network')fields=field('name','Nome da rede',item.name,'text','required maxlength="180"')+select('church_id','Igreja',db.churches,item.church_id)+`<label>Tipo<select name="kind"><option value="regular">Rede regular</option><option value="kids" ${item.kind==='kids'?'selected':''}>Rede Kids</option></select></label>`;
 if(view==='cell')fields=field('name','Nome da célula',item.name,'text','required maxlength="180"')+select('church_id','Igreja',db.churches,item.church_id)+select('network_id','Rede',db.networks,item.network_id)+`<label>Situação da célula<select name="is_paused"><option value="false">Está acontecendo</option><option value="true" ${item.is_paused?'selected':''}>Não está acontecendo</option>${db.networks.some(n=>n.id===item.network_id&&n.kind==='kids')?`<option value="institutional" ${item.is_institutional?'selected':''}>Institucional</option>`:''}</select></label>`+window.VideiraWeekly.fields(item)+window.VideiraLocation.fields(item)+select('leader_id','Líder',db.profiles.filter(x=>x.active&&['lider','discipulador','pastor','master','supervisor','predio'].includes(x.role)),item.leader_id,window.VideiraUsername.name,true)+select('discipler_id','Discipulador',db.profiles.filter(x=>x.active&&x.role==='discipulador'),item.discipler_id,window.VideiraUsername.name,true);
 if(view==='person')fields=`
  <div class="profile-photo-row wide">
   <div id="memberPhotoPreview" class="profile-avatar"><span aria-label="Sem foto">—</span></div>
   <div>
    <label>Foto do membro ou visitante (opcional)<input id="memberPhotoFile" type="file" accept="image/jpeg,image/png,image/webp"></label>
    <small>JPG, PNG ou WebP · até 10 MB</small>
    <div class="actions"><button type="button" class="secondary" id="cropMemberPhoto" hidden>Ajustar enquadramento</button></div>
    <p id="memberPhotoFeedback" role="status"></p>
   </div>
  </div>`+field('full_name','Nome completo',item.full_name,'text','required maxlength="180"')+(!edit||memberTransferRoles.has(db.profile.role)
  ?memberCellField(item.cell_id)
  :`<label>Célula<input value="${esc(label(db.cells,item.cell_id))}" readonly></label>`)+field('phone','Telefone (opcional)',item.phone,'tel',window.VideiraPhone.attributes)+field('birth_date','Data de nascimento (opcional)',item.birth_date,'date','autocomplete="bday"')+`<label>Categoria<select name="category"><option value="Visitante">Visitante</option><option value="Membro" ${item.category==='Membro'?'selected':''}>Membro da célula</option></select></label><label>Batismo<select name="baptized">${['Não informado','Sim','Não'].map(v=>`<option ${item.baptized===v?'selected':''}>${v}</option>`).join('')}</select></label><label>Estado civil<select name="marital_status">${['Não informado','Solteiro(a)','Casado(a)','Divorciado(a)','Viúvo(a)'].map(v=>`<option ${item.marital_status===v?'selected':''}>${v}</option>`).join('')}</select></label><label>Dizimista<select name="is_tither" ${db.leader_edit?.tither_editable?'':'disabled'}><option value="">Não informado</option><option value="true" ${item.is_tither===true?'selected':''}>Sim</option><option value="false" ${item.is_tither===false?'selected':''}>Não</option></select></label>`;
 return `<article class="panel"><h2>${edit?'Editar cadastro':'Novo cadastro'}</h2><form id="entityForm" class="gridform">${fields}<div class="wide actions"><button>Salvar cadastro</button>${edit?'<button type="button" class="secondary" id="cancelEdit">Cancelar edição</button>':''}${edit&&view==='person'&&db.profile.role==='master'?'<button type="button" class="secondary" id="deleteRegistration">Excluir cadastro</button>':''}</div></form>${view==='person'&&edit&&item.active&&item.category==='Membro'&&db.profile.role==='master'?'<div class="actions"><button class="secondary" id="createMemberLeader" type="button" hidden>Criar acesso de liderança</button><span id="memberLeaderStatus" role="status"></span></div>':''}${view==='person'?'<p><small>O acompanhamento do discipulado registra presenças e o início dos cursos.</small></p>':''}</article>`;
}
let cellSearch = '', cellStatus = '';

function cellFilters() {
 return `<div class="gridform">
  <label>Pesquisar células<input id="cellSearch" type="search" value="${esc(cellSearch)}" placeholder="Célula, discipulador, líder, rede ou endereço…" autocomplete="off"></label>
  <label>Situação<select id="cellStatus">
   <option value="">Todas as situações</option>
   <option value="active" ${cellStatus==='active'?'selected':''}>Está acontecendo</option>
   <option value="paused" ${cellStatus==='paused'?'selected':''}>Não está acontecendo</option>
  </select></label>
 </div><p id="cellSearchEmpty" role="status" hidden>Nenhuma célula encontrada para esses filtros.</p>`;
}

function bindCellFilters() {
 const search = $('#cellSearch'), situation = $('#cellStatus'), empty = $('#cellSearchEmpty');
 const leadership = new Map([...(db.cell_leadership || []), ...db.profiles].map(profile => [profile.id, window.VideiraUsername.name(profile)]));
 const entries = [...document.querySelectorAll('#workspace tbody tr')].map((row,index) => {
  const cell = db.cells[index];
  const address = cell.address_details || {};
  const parts = [cell.name, leadership.get(cell.discipler_id), leadership.get(cell.leader_id),
   label(db.networks, cell.network_id), cell.private_address, address.street, address.house_number,
   address.complement, address.neighborhood, address.city, address.state, address.postal_code];
  return { row, text: normalizeSearch(parts.join(' ')).replace(/[^\p{L}\p{N}]+/gu, ' '), paused: Boolean(cell.is_paused) };
 });
 const update = () => {
  cellSearch = search.value;
  cellStatus = situation.value;
  const terms = normalizeSearch(cellSearch).split(/[^\p{L}\p{N}]+/u).filter(Boolean);
  for (const { row, text, paused } of entries) {
   row.hidden = (cellStatus !== '' && paused !== (cellStatus === 'paused'))
    || !terms.every(term => text.includes(term));
  }
  empty.hidden = !entries.length || entries.some(({ row }) => !row.hidden);
 };
 search.oninput = update;
 situation.onchange = update;
 update();
}

function entityList(){const headers=view==='church'?['Igreja','Município','']:view==='network'?['Rede','Igreja','Tipo','']:view==='cell'?['Célula','Rede','Encontro','Situação','']:['Nome','Categoria','Célula',''];return `<article class="panel">${view==='person'?`<label class="member-search">Pesquisar cadastros<input id="memberSearch" type="search" value="${esc(memberSearch)}" placeholder="Nome, célula, nascimento, telefone…" autocomplete="off"></label><p id="memberSearchEmpty" role="status" hidden>Nenhum cadastro encontrado para essa busca.</p>`:view==='cell'?cellFilters():''}${table(headers,(view==='person'?db.people.filter(person=>!person.leadership_member):view==='cell'?db.cells.filter(c=>!c.address_details?.unassigned):db[list[view]]).map(x=>[...(view==='church'?[esc(x.name),esc(x.municipality)]:view==='network'?[esc(x.name),esc(label(db.churches,x.church_id)),x.kind==='kids'?'Kids':'Regular']:view==='cell'?[esc(x.name),esc(label(db.networks,x.network_id)),esc(x.meeting_schedule),x.is_institutional?'Institucional':x.is_paused?'Não está acontecendo':'Está acontecendo']:[window.VideiraDashboard.personName(x.id,x.full_name),esc(x.membership_status || x.category),esc(label(db.cells,x.cell_id))]),view==='cell'&&!cellEditorRoles.has(db.profile.role)&&!db.leader_edit?.editable_cell_ids?.includes(x.id)?'':`<button class="secondary" data-edit="${x.id}">Editar</button>`]))}</article>`}
function meetingCells(){return db.cells.filter(c=>c.active!==false&&c.leader_id===db.profile.id)}
function meeting(){const cells=meetingCells();return `<section class="meeting-picker"><h2>Escolha a célula para fazer a chamada</h2><p>Cada cartão mostra o dia e horário semanal cadastrados.</p><div class="notice">Aqui aparecem somente as células vinculadas a você como líder.</div><div class="meeting-cell-grid">${cells.map(c=>`<button type="button" class="meeting-cell-card${c.is_paused?' meeting-cell-paused':''}" data-meeting-cell="${esc(c.id)}" aria-pressed="false" aria-controls="meetingEntry"><svg class="meeting-card-icon" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" aria-hidden="true"><rect x="3" y="5" width="18" height="16" rx="3"/><path d="M7 2v6m10-6v6M3 11h18m-13 4h3m2 0h3"/></svg><strong>${esc(c.name)}</strong><span class="meeting-card-schedule">${c.is_paused?'Não está acontecendo':esc(c.meeting_schedule||'Dia e horário ainda não informados')}</span><small>${c.is_institutional?'Institucional · chamada por quantidade':db.people.filter(p=>p.cell_id===c.id).length+' pessoa(s) cadastrada(s)'}</small><span class="meeting-card-action">Fazer chamada →</span></button>`).join('')||'<div class="empty">Nenhuma célula disponível para sua chamada. Confira o vínculo do líder no cadastro da célula.</div>'}</div></section><article class="panel meeting-entry" id="meetingEntry" hidden><div class="meeting-entry-heading"><div><small>CHAMADA DA CÉLULA</small><h2 id="meetingCellTitle"></h2><p id="meetingCellSchedule"></p></div><button type="button" class="secondary" id="closeMeeting">Voltar às células</button></div><p>Confira os participantes e salve a chamada após o encontro. A data não pode ser futura, repetir ou preceder o último encontro registrado.</p><form id="meetingForm"><input type="hidden" name="cell_id"><div class="meeting-today"><span>Data do encontro: <strong id="meetingDateDisplay"></strong></span><details id="changeMeetingDate"><summary>Alterar data</summary>${field('date','Data do encontro','','date','required')}</details></div><p id="meetingDateHelp" class="notice" role="status"></p><div id="attendance" style="margin-top:20px"></div><div id="cellTrainee" class="notice" hidden>
 <label>Líder em treinamento (opcional)<select id="cellTraineeSelect"></select></label>
 <div class="actions"><button type="button" class="secondary" id="saveCellTrainee">Salvar líder em treinamento</button></div>
 <small id="cellTraineeStatus" role="status"></small>
 </div><div class="actions"><button id="saveMeeting">Salvar presenças</button><button type="button" class="secondary" id="markAll">Marcar todos</button></div></form></article>${callHistory()}`}
function callHistory(){if(!['master','supervisor','predio','pastor','obreiro','supervisora_kids'].includes(db.profile.role))return '';const rows=(items,removed)=>table(['Data','Célula','Ações'],items.slice().sort((a,b)=>b.meeting_date.localeCompare(a.meeting_date)).map(m=>[esc(m.meeting_date.split('-').reverse().join('/')),esc(label(db.cells,m.cell_id)),`<button type="button" class="secondary" data-call-archive="${esc(m.id)}" data-restore="${removed}">${removed?'Restaurar':'Excluir chamada'}</button>`]));return `<article class="panel"><h2>Chamadas salvas</h2><p>Somente as células sob sua gestão. Chamadas excluídas saem dos relatórios e podem ser restauradas. A categoria atual dos membros é preservada.</p>${rows(db.meetings,false)}<details class="archived-calls"><summary>Chamadas excluídas (${(db.archived_meetings||[]).length})</summary>${rows(db.archived_meetings||[],true)}</details></article>`}
const kidsRoleNames={pastor:'Pastora Kids',obreiro:'Obreira',discipulador:'Discipuladora Kids'};
const isKidsNetwork=id=>db.networks.some(network=>network.id===id&&network.kind==='kids');
const roleName=profile=>(isKidsNetwork(profile.network_id)&&kidsRoleNames[profile.role])||roles[profile.role];
function assignKidsSupervisorScope(data, currentNetwork, preferredChurch){
 if(data.role!=='supervisora_kids')return true;
 const kids=db.networks.filter(network=>network.kind==='kids');
 const reference=kids.find(network=>network.id===currentNetwork)
  || kids.find(network=>network.church_id===preferredChurch) || kids[0];
 if(!reference)return false;
 data.church_id=reference.church_id;
 data.network_id=reference.id;
 return true;
}
function updateRoleOptions(form){
 const kids=isKidsNetwork(form.elements.network_id.value);
 for(const option of form.elements.role.options){
  if(roles[option.value])option.textContent=(kids&&kidsRoleNames[option.value])||roles[option.value];
 }
}
const accountRoleOrder={master:0,supervisor:1,supervisora_kids:1,pastor:2,predio:3,obreiro:4,discipulador:5,lider:6};
const accountNameOrder=new Intl.Collator('pt-BR',{sensitivity:'base',numeric:true});
function accountColumns(profile){
 const churchAndNetwork=profile.role==='supervisora_kids'?'Redes Kids de todas as igrejas':['master','supervisor'].includes(profile.role)?'Todas as igrejas e redes':
  label(db.churches,profile.church_id)+' / '+(profile.role==='predio'||profile.role==='obreiro'&&!profile.network_id
   ?'Todas as redes':label(db.networks,profile.network_id));
 return [window.VideiraUsername.name(profile),profile.username?'@'+profile.username:'—',roleName(profile),churchAndNetwork,profile.active?'Ativo':'Desativado'];
}
function linkedProfiles(){
 const terms=normalizeSearch(accountSearch).split(/\s+/).filter(Boolean);
 return db.profiles.filter(profile=>{
  const matchesRole=!accountRoleFilter||profile.role===accountRoleFilter;
  const matchesChurch=!accountChurchFilter||(accountChurchFilter==='__global__'
   ?['master','supervisor'].includes(profile.role):profile.church_id===accountChurchFilter);
  const text=normalizeSearch(accountColumns(profile).join(' '));
  return matchesRole&&matchesChurch&&terms.every(term=>text.includes(term));
 }).sort((a,b)=>(accountRoleOrder[a.role]??99)-(accountRoleOrder[b.role]??99)||
  accountNameOrder.compare(window.VideiraUsername.name(a),window.VideiraUsername.name(b))||accountNameOrder.compare(a.username,b.username));
}
function linkedAccountTable(){
 const profiles=linkedProfiles(),master=db.profile.role==='master',editable=new Set(db.leader_edit?.editable_leader_ids||[]),actions=master||profiles.some(p=>editable.has(p.id));
 const headers=['Nome','@login','Função','Igreja / rede','Estado'];
 if(actions)headers.push('Ações');
 if(!profiles.length)return '<div class="empty">'+(accountSearch.trim()||accountRoleFilter||accountChurchFilter
  ?'Nenhuma conta encontrada para essa busca e filtros.':'Nenhum cadastro neste escopo.')+'</div>';
 return table(headers,profiles.map(profile=>{
  const row=accountColumns(profile).map(esc);
  if(master)row[0]=window.VideiraDashboard.personName(profile.id,window.VideiraUsername.name(profile));
  if(actions)row.push(master||editable.has(profile.id)?`<button type="button" class="secondary" data-account-edit="${esc(profile.id)}">Editar conta</button>`:'');
  return row;
 }));
}
function linkedAccountCount(){const n=linkedProfiles().length;return n+' de '+db.profiles.length+' '+(db.profiles.length===1?'conta':'contas')}
async function requestLeadershipPhoto(id, photo) {
 const key = 'leadership:' + id;
 if (photo === undefined) return cachedAvatar(key,()=>call('leadership_photo',{id}));
 const result = await call('leadership_photo',{id,photo});
 avatarRequests.delete(key);
 return result;
}
function accountCreationRoles(){return db.profile.role==='master'?['lider','master','supervisor','supervisora_kids','discipulador','predio','pastor','obreiro']:(db.account_creation?.allowed_roles||[])}
function accounts(){const master=db.profile.role==='master',canCreate=accountCreationRoles().length>0;return `${canCreate?`<article class="panel"><h2>Cadastrar acesso da liderança</h2><p>${db.account_creation?.requires_cell?'Crie um acesso de líder para uma célula do seu discipulado. O vínculo como líder da célula deve ser definido pela gestão responsável.':'Crie o acesso e depois vincule o líder ou discipulador à célula correspondente na aba Células.'}</p>${`<form id="accountForm" class="gridform">${window.VideiraLeadershipPhoto.field()}${field('display_name','Nome completo','','text','required maxlength="180" autocomplete="name"')}${field('username','Nome de usuário','','text','required maxlength="80" autocomplete="off" autocapitalize="none" spellcheck="false" placeholder="Ex.: maria.silva"')}${field('phone','Telefone celular (opcional)','','tel',window.VideiraPhone.attributes)}${field('birth_date','Data de nascimento (opcional)','','date','autocomplete="bday"')}${field('email','E-mail (opcional)','','email','maxlength="254" autocomplete="off"')}${select('church_id','Igreja',master?db.churches:db.account_creation.churches)}<label>Rede<select name="network_id" required><option value="">Selecione a igreja primeiro</option></select></label>${db.account_creation?.requires_cell?select('creation_cell_id','Célula do seu discipulado',db.account_creation.cells,''):' '}<label>Função<select name="role" required>${accountCreationRoles().map(role=>`<option value="${role}">${esc(roles[role])}</option>`).join('')}</select></label>${field('password','Senha inicial','','password','required minlength="8" maxlength="128" autocomplete="new-password"')}${field('confirm_password','Confirme a senha inicial','','password','required minlength="8" maxlength="128" autocomplete="new-password"')}<div class="notice wide">A senha inicial precisa ter de 8 a 128 caracteres. Entregue o usuário e a senha à pessoa por um meio privado. O e-mail é opcional: o acesso funciona com usuário e senha. Este cadastro não envia e-mail automaticamente. O e-mail não será exibido na lista de liderança nem no site público.</div><div class="notice wide" id="accountScope"></div><div class="wide actions"><button>Criar cadastro e acesso</button></div></form>`}</article>`:''}<article class="panel"><div class="account-list-toolbar"><div><h2>Contas vinculadas</h2><small id="accountCount" aria-live="polite">${linkedAccountCount()}</small></div><div class="account-list-filters"><label>Pesquisar contas<input id="accountSearch" type="search" value="${esc(accountSearch)}" placeholder="Nome, usuário, função, igreja, rede ou estado…" autocomplete="off"></label><label>Filtrar por função<select id="accountRoleFilter"><option value="">Todas as funções</option>${Object.keys(accountRoleOrder).map(role=>`<option value="${role}" ${accountRoleFilter===role?'selected':''}>${roles[role]}</option>`).join('')}</select></label><label>Filtrar por igreja<select id="accountChurchFilter"><option value="">Todas as igrejas</option><option value="__global__" ${accountChurchFilter==='__global__'?'selected':''}>Acesso a todas (Master/Supervisor)</option>${db.churches.slice().sort((a,b)=>accountNameOrder.compare(a.name,b.name)).map(c=>`<option value="${c.id}" ${accountChurchFilter===c.id?'selected':''}>${esc(c.name)}</option>`).join('')}</select></label></div></div><p class="account-order-note">Master · Pastor Supervisor · Pastor de Rede · Pastor de Prédio · Obreiros · Discipulador · Líder de Célula</p><div id="linkedAccounts">${linkedAccountTable()}</div></article>`}

function bindBirthdayCarousel(panel) {
 const track = panel.querySelector('.birthday-grid');
 const controls = panel.querySelector('.birthday-controls');
 const [previous, next] = controls.querySelectorAll('button');
 const motion = matchMedia('(prefers-reduced-motion: reduce)');
 const update = () => {
  const limit = track.scrollWidth - track.clientWidth;
  controls.hidden = limit < 2;
  previous.setAttribute('aria-disabled', String(track.scrollLeft < 2));
  next.setAttribute('aria-disabled', String(track.scrollLeft >= limit - 2));
 };
 for (const [button, direction] of [[previous, -1], [next, 1]]) {
  button.onclick = () => {
   if (button.getAttribute('aria-disabled') === 'true') return;
   const gap = parseFloat(getComputedStyle(track).columnGap);
   track.scrollBy({
    left: direction * (track.firstElementChild.getBoundingClientRect().width + gap),
    behavior: motion.matches ? 'instant' : 'smooth'
   });
  };
 }
 track.addEventListener('scroll', update, {passive: true});
 if (window.ResizeObserver) new ResizeObserver(update).observe(track);
 update();
}

const birthdayPeriodFormatter=new Intl.DateTimeFormat('en-CA',{timeZone:'America/Maceio',year:'numeric',month:'2-digit'});
const birthdayLoads=new WeakSet();
function birthdayPeriod(date=new Date()){
 const parts=birthdayPeriodFormatter.formatToParts(date);
 return parts.find(part=>part.type==='year').value+'-'+parts.find(part=>part.type==='month').value;
}
function refreshBirthdayMonth(){
 const panel=$('#birthdaysPanel');
 if(document.visibilityState!=='hidden'&&panel&&panel.dataset.birthdayPeriod!==birthdayPeriod())loadBirthdays(panel);
}
// A page left open must not keep last month's list, including after device sleep.
setInterval(refreshBirthdayMonth,60000);
window.addEventListener('focus',refreshBirthdayMonth);
window.addEventListener('pageshow',refreshBirthdayMonth);
document.addEventListener('visibilitychange',refreshBirthdayMonth);
async function loadBirthdays(panel) {
 if(!panel?.isConnected||birthdayLoads.has(panel))return;
 const period=birthdayPeriod();
 birthdayLoads.add(panel);
 panel.innerHTML='<h2>Aniversariantes do mês</h2><p role="status">Carregando aniversariantes…</p>';
 try {
  const {month,entries}=await call('birthdays');
  if(!panel.isConnected)return;
  if(period!==birthdayPeriod())return;
  if(Number(month)!==Number(period.slice(5)))throw Error('Não foi possível atualizar os aniversariantes deste mês. Tentaremos novamente automaticamente.');
  const monthName=new Intl.DateTimeFormat('pt-BR',{month:'long',timeZone:'UTC'})
   .format(new Date(Date.UTC(2000,month-1,1)));
  const cellsById=new Map(db.cells.map(cell=>[cell.id,cell]));
  const cards=entries.map(person=>{
   const date=String(person.day).padStart(2,'0')+'/'+String(month).padStart(2,'0');
   const members=db.people.filter(member=>person.member_photo_id
    ? member.id===person.member_photo_id
    : member.category===person.kind&&member.full_name===person.name
     && member.birth_date?.slice(5)===date.split('/').reverse().join('-')
     && cellsById.get(member.cell_id)?.name===person.group_name);
   const accounts=db.profiles.filter(profile=>profile.role===person.kind&&profile.display_name===person.name);
   const account=accounts.length===1?accounts[0]:null;
   const linkedCells=account?db.cells.filter(cell=>[cell.leader_id,cell.discipler_id].includes(account.id)):[];
   const networkIds=person.kind==='Membro'
    ? (members.length===1?[cellsById.get(members[0].cell_id)?.network_id]:[])
    : linkedCells.length?linkedCells.map(cell=>cell.network_id):[account?.network_id];
   const networks=[...new Set(networkIds.filter(Boolean).map(id=>label(db.networks,id)).filter(Boolean))];
   const cellName=person.kind==='Membro'?person.group_name:
    [...new Set(linkedCells.map(cell=>cell.name))].join(', ');
   return `<li class="birthday-card">
    <span class="birthday-avatar" aria-hidden="true"${person.member_photo_id?` data-person-photo="${esc(person.member_photo_id)}"`:''}${person.photo_url?` data-photo-url="${esc(person.photo_url)}"`:''}>
     ${esc(personInitials(person.name))}
    </span>
    <div class="birthday-copy"><div class="birthday-name"><strong>${esc(person.name)}</strong><span class="birthday-date">${date}</span></div>
     <span>${esc(cellName||'Célula não informada')}</span>
     <span>${esc(networks.join(', ')||'Rede não informada')}</span>
    </div>
   </li>`;
  });
  panel.innerHTML=`<div class="birthday-header">
   <h2>Aniversariantes de ${esc(monthName)}</h2>
   ${cards.length?`<div class="birthday-controls" hidden>
      <button type="button" class="secondary" aria-label="Aniversariantes anteriores" aria-controls="birthdayTrack"><svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><path d="m15 6-6 6 6 6"/></svg></button>
      <button type="button" class="secondary" aria-label="Próximos aniversariantes" aria-controls="birthdayTrack"><svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><path d="m9 6 6 6-6 6"/></svg></button>
     </div>`:''}
  </div>`+(cards.length?`<ul id="birthdayTrack" class="birthday-grid" tabindex="0" aria-label="Aniversariantes do mês">${cards.join('')}</ul>`:
    '<p>Nenhum aniversário cadastrado neste mês no seu escopo.</p>');
  panel.dataset.birthdayPeriod=period;
  if(cards.length)bindBirthdayCarousel(panel);
  loadPersonPhotos(panel);
 } catch(error) {
  if(panel.isConnected){
   delete panel.dataset.birthdayPeriod;
   panel.innerHTML='<h2>Aniversariantes do mês</h2><p role="status"></p>';
   panel.querySelector('[role=status]').textContent=error.message||'Não foi possível carregar os aniversariantes. Tentaremos novamente automaticamente.';
  }
 } finally {
  birthdayLoads.delete(panel);
  if(panel.isConnected&&period!==birthdayPeriod())refreshBirthdayMonth();
 }
}

function managementTabs(){return ['overview','profile',...(discipleshipRoles.has(db.profile.role)?['discipleship']:[]),...(['master','supervisor'].includes(db.profile.role)?['church','network','cell']:db.profile.role==='predio'?['network','cell']:['pastor','obreiro','supervisora_kids'].includes(db.profile.role)?['cell']:[]),'person','meeting',...(db.profile.role==='discipulador'||db.worship_scope?.cells?.some(c=>c.can_record)?['worship']:[]),'reports','accounts',...(db.profile.role==='master'?['audit','site']:[])];}
function openManagementSection(section){
 const url=new URL(location.href);
 if(url.searchParams.has('metric')){
  for(const key of ['metric','from','to','church'])url.searchParams.delete(key);
 }
 if(section==='overview')url.searchParams.delete('painel');
 else url.searchParams.set('painel',section);
 if(url.href!==location.href)history.pushState(null,'',url);
 document.title='Gestão · Igreja Videira';
 view=section;
}
function render(){const menuScroll=$('.shell > aside > nav')?.scrollLeft??0;
 const previousIdentity=$('#identityPhoto');
 const retainedIdentity=previousIdentity?.dataset.profileId===db.profile.id?previousIdentity:null;
 const tabs=managementTabs();
 if(view!=='metric'&&!tabs.includes(view)){
  const url=new URL(location.href);
  url.searchParams.delete('painel');
  history.replaceState(null,'',url);
  view='overview';
  edit=null;
 }
 const identityName=db.profile.card_name?.trim()||db.profile.username||db.profile.display_name;
$('#app').innerHTML=`<div class="shell"><aside><img class="management-logo" src="assets/logo.png" alt="Videira"><div class="identity"><div><span class="attendance-avatar identity-photo" id="identityPhoto" data-profile-id="${esc(db.profile.id)}" aria-hidden="true">${esc(personInitials(identityName))}</span>${esc(identityName)}<small>${roleName(db.profile)}</small></div><button class="secondary" id="logout">Sair</button></div><nav aria-label="Gestão">${tabs.map(v=>`<button data-view="${v}" class="${view===v?'active':''}">${names[v]}</button>`).join('')}</nav></aside><main class="main ${view==='overview'?'dashboard-main':''}"><div class="top"><a href="index.html">Ver site ↗</a></div>${view==='overview'?'':`<div class="heading ${view==='metric'?'directory-heading':''}"><small>${view==='metric'?'Gestão / Visão geral':'IGREJA VIDEIRA / GESTÃO'}</small><h1>${view==='metric'?window.VideiraDashboard.metricTitle(db,metricKind)||'Indicador':names[view]}</h1>${view==='metric'?'<a class="directory-back" href="gestao.html?v=20261112-panel-nav">← Voltar à Visão geral</a>':'<p>Somente os registros permitidos ao seu perfil.</p>'}</div>`}<div id="status" role="status" aria-live="polite"></div><div id="workspace">${view==='overview'?overview():view==='metric'?'<section id="metricPage" class="dashboard"></section>':view==='discipleship'?'<div id="discipleshipPanel"></div>':view==='audit'?'<div id="masterAudit"></div>':view==='site'?'<div id="siteEditor"></div>':view==='profile'?'<div id="myProfile"></div>':list[view]?entityForm()+entityList():view==='meeting'?meeting():view==='worship'?'<div id="worshipPanel"></div>':view==='reports'?'<div id="personReports"></div>':accounts()}</div><small>Gravação no servidor. Membros, telefones e presenças não são publicados no site.</small></main></div>`;if(retainedIdentity)$('#identityPhoto').replaceWith(retainedIdentity);$('.shell > aside > nav').scrollLeft=menuScroll;bind();}
function bindMemberPhoto(form,id){
 const file=form.querySelector('#memberPhotoFile');
 const preview=form.querySelector('#memberPhotoPreview');
 const feedback=form.querySelector('#memberPhotoFeedback');
 const photo={processing:false,image:null};
 const adjust=form.querySelector('#cropMemberPhoto');
 let selection=0,original=null,position=null;
 const show=(value,alt)=>{
  const img=document.createElement('img');
  img.src='data:image/jpeg;base64,'+value;
  img.alt=alt;
  preview.replaceChildren(img);
 };
 if(id)requestPersonPhoto(id).then(photo_base64=>{
  if(!form.isConnected||!photo_base64)return;
  if(!original)original='data:image/jpeg;base64,'+photo_base64;
  if(!photo.image){
   show(photo_base64,'Foto atual do membro');
   adjust.hidden=false;
  }
 }).catch(()=>{
  if(form.isConnected&&selection===0)feedback.textContent='Não foi possível carregar a foto atual.';
 });
 const editPhoto=async(source,trigger)=>{
  if(photo.processing||busy)return;
  const version=++selection;
  photo.processing=true;
  feedback.textContent='';
  try{
   const image=await window.VideiraProfile.cropPhoto(source,trigger,source===original?position:null);
   if(!image||version!==selection||!form.isConnected)return;
   original=source;
   position=image.position;
   photo.image=image.value;
   adjust.hidden=false;
   show(image.value,'Prévia da foto do membro');
   feedback.textContent='Salve o cadastro para confirmar a foto.';
  }catch(error){
   if(version===selection)feedback.textContent=error.message;
  }finally{
   if(version===selection){photo.processing=false;file.value=''}
  }
 };
 file.onchange=()=>{if(file.files[0])editPhoto(file.files[0],file)};
 adjust.onclick=()=>editPhoto(original,adjust);
 return photo;
}

function personInitials(name){
 const parts=name.trim().split(/\s+/);
 return (Array.from(parts[0])[0]||'—').toUpperCase()+
  (parts.length>1?Array.from(parts.at(-1))[0].toUpperCase():'');
}

async function loadPersonPhotos(list){
 const avatars=[...list.querySelectorAll('[data-person-photo],[data-photo-url]')];
 let next=0;
 async function load(){
  while(next<avatars.length){
   const avatar=avatars[next++];
   if(!avatar.isConnected||list.closest('[hidden]'))return;
   try {
    let url=avatar.dataset.photoUrl;
    if(!url){
     const photo_base64=await requestPersonPhoto(avatar.dataset.personPhoto);
     if(!photo_base64||!avatar.isConnected)continue;
     url='data:image/jpeg;base64,'+photo_base64;
    }
    const image=document.createElement('img');
    image.alt='';
    image.onload=()=>{if(avatar.isConnected)avatar.replaceChildren(image)};
    image.src=url;
   } catch {
    // Keep the initials if the photo cannot be loaded.
   }
  }
 }
 await Promise.all(Array.from({length:Math.min(4,avatars.length)},load));
}

function renderManagementRoute(){
 readManagementRoute();
 memberForLeaderAccess=null;
 document.title='Gestão · Igreja Videira';
 render();
 window.scrollTo(0,0);
 const heading=$('main h1');
 if(heading){
  heading.tabIndex=-1;
  heading.focus({preventScroll:true});
 }
}

$('#app').addEventListener('click',event=>{
 const link=event.target.closest('a[data-dash-metric],a.directory-back');
 if(!link||!session||!db||event.defaultPrevented||event.button!==0||
    event.metaKey||event.ctrlKey||event.shiftKey||event.altKey)return;
 event.preventDefault();
 history.pushState(null,'',link.href);
 renderManagementRoute();
});
window.addEventListener('popstate',()=>{
 if(session&&db)renderManagementRoute();
});

const requestPersonPhoto = id => cachedAvatar('person:'+id,async ()=>(await call('person_photo',{id})).photo_base64);
async function requestDirectoryPhoto(id, leadershipMember) {
 if (leadershipMember) {
  try {
   const avatar=await cachedAvatar('member-leadership:'+id,()=>call('member_leadership_avatar',{p_member_id:id}));
   if (avatar.own&&ownProfile?.photo_url) return {source:ownProfile.photo_url};
   if (avatar.photo) return avatar.photo;
  } catch {
   // The member photo is still available independently of the leadership photo.
  }
 }
 return requestPersonPhoto(id);
}


async function showIdentityPhoto() {
 const profile=db.profile;
 const key=JSON.stringify([profile.id,profile.role,ownProfile?.photo_url||'']);
 const apply=entry=>{
  const avatar=$('#identityPhoto');
  if(identityPhotoState!==entry||db?.profile.id!==profile.id||avatar?.dataset.profileId!==profile.id)return;
  if(entry.image){if(avatar.firstChild!==entry.image)avatar.replaceChildren(entry.image)}
  else if(entry.ready)avatar.textContent=personInitials(db.profile.card_name?.trim()||db.profile.username||db.profile.display_name);
 };
 if(identityPhotoState?.key===key){
  const entry=identityPhotoState;
  if(entry.ready){apply(entry);return}
  await entry.pending;apply(entry);return;
 }
 const entry={key,image:null,ready:false,pending:null};
 identityPhotoState=entry;
 entry.pending=(async()=>{
  async function decode(source){
   if(!source)return null;
   const image=new Image();image.alt='';image.src=source;
   try{await image.decode();return image}catch{return null}
  }
  let image=await decode(ownProfile?.photo_url);
  if(!image&&['supervisor','supervisora_kids','pastor','predio','obreiro','discipulador','lider'].includes(profile.role)){
   try{
    const response=await fetch(cfg.url+'/rest/v1/rpc/videira_public_leadership_photo',{
     method:'POST',headers:{apikey:cfg.publicKey,Authorization:'Bearer '+cfg.publicKey,'Content-Type':'application/json'},
     body:JSON.stringify({p_id:profile.id}),signal:AbortSignal.timeout(10000)
    });
    if(response.ok){const photo=await response.json();if(typeof photo==='string'&&photo)image=await decode('data:image/jpeg;base64,'+photo)}
   }catch{/* Keep initials when neither photo is available. */}
  }
  entry.image=image;entry.ready=true;
 })();
 await entry.pending;apply(entry);
}

async function openAuditRegistration(kind,id,onSaved){
 if(db.profile.role!=='master')return;
 if(kind==='profile')return window.VideiraAccountEditor.open({id,call,requestPhoto:requestLeadershipPhoto,churches:db.churches,networks:db.networks,regularCells:db.cells.filter(c=>c.active&&!c.is_paused&&db.networks.some(n=>n.id===c.network_id&&n.kind==='regular')),people:db.people,roles,updateRoleOptions,assignKidsSupervisorScope,selfId:db.profile.id,onSaved,onReset:()=>status('Senha da conta redefinida.')});
 const item=db.people.find(p=>p.id===id);if(!item)return status('Cadastro indisponível. Atualize a lista.',true);
 const markup=entityForm('person',id);if(!markup)return status('Este membro é gerenciado pela conta de liderança vinculada.',true);
 const dialog=document.createElement('dialog');dialog.className='account-editor audit-member-editor';dialog.setAttribute('aria-label','Revisar cadastro de '+item.full_name);
 dialog.innerHTML='<div class="account-editor-head"><div><h2>Revisar cadastro</h2><p>'+esc(item.full_name)+'</p></div><button type="button" class="secondary" data-close-review>Fechar</button></div>'+markup+'<p data-review-message role="status" aria-live="polite"></p>';
 document.body.append(dialog);dialog.showModal();dialog.addEventListener('close',()=>dialog.remove(),{once:true});
 dialog.querySelector('#createMemberLeader')?.parentElement.remove();dialog.querySelector('.panel > h2')?.remove();
 const form=dialog.querySelector('#entityForm');bindMemberCell(form);const message=dialog.querySelector('[data-review-message]'),photo=bindMemberPhoto(form,id);let saving=false;
 window.VideiraPhone.bind(form.elements.phone);
 const close=()=>{if(!saving&&!photo.processing)dialog.close()};dialog.querySelector('[data-close-review]').onclick=close;dialog.querySelector('#cancelEdit').onclick=close;
 dialog.addEventListener('cancel',e=>{if(saving||photo.processing)e.preventDefault()});
 const lock=disabled=>dialog.querySelectorAll('button').forEach(b=>b.disabled=disabled);
 form.onsubmit=async e=>{e.preventDefault();if(saving||photo.processing)return;saving=true;busy=true;lock(true);message.textContent='Salvando cadastro…';
 const data={...Object.fromEntries(new FormData(form)),id,original_cell_id:item.cell_id};if(photo.image)data.photo_base64=photo.image;
 try{await call('person',data);avatarRequests.clear();await onSaved();dialog.close()}catch(error){message.textContent=error.message}finally{saving=false;busy=false;lock(false)}
 };
 const remove=dialog.querySelector('#deleteRegistration');if(remove)remove.onclick=async()=>{if(saving||photo.processing)return;if(!confirm('Excluir o cadastro de '+item.full_name+'? O histórico será preservado e a exclusão poderá ser desfeita em Cadastros excluídos.'))return;saving=true;busy=true;lock(true);try{await call('registration_archive',{p_kind:'person',p_id:id,p_restore:false});await onSaved();dialog.close()}catch(error){message.textContent=error.message}finally{saving=false;busy=false;lock(false)}};
}

async function bindRegistrationTrash(){
 if(db.profile.role!=='master'||!['person','accounts'].includes(view))return;
 const panel=document.createElement('article');panel.className='panel';
 const host=document.querySelector('#workspace');
 if(!host)return;host.append(panel);
 try{const items=await call('registration_trash');if(!panel.isConnected)return;
 panel.innerHTML='<details><summary>Cadastros excluídos ('+items.length+')</summary><p>A exclusão retira o cadastro das listas e bloqueia o acesso. O histórico é preservado.</p>'+items.map(item=>`<p>${esc(item.name)} · ${item.kind==='profile'?'Liderança':'Membro'} <button type="button" class="secondary" data-restore-registration="${esc(item.id)}" data-kind="${item.kind}">Restaurar</button></p>`).join('')+'</details>';
 panel.onclick=async event=>{const b=event.target.closest('[data-restore-registration]');if(!b)return;b.disabled=true;try{await call('registration_archive',{p_kind:b.dataset.kind,p_id:b.dataset.restoreRegistration,p_restore:true});await reload();render()}catch(e){status(e.message,true);b.disabled=false}};
 }catch(e){panel.textContent=e.message}
}
function bind(){
 bindRegistrationTrash();
 const deletion=$('#deleteRegistration');if(deletion)deletion.onclick=async()=>{
 if(!confirm('Excluir este cadastro? Ele sairá das listas e poderá ser restaurado em Cadastros excluídos.'))return;
 deletion.disabled=true;try{await call('registration_archive',{p_kind:'person',p_id:edit});edit=null;await reload();render()}catch(e){status(e.message,true);deletion.disabled=false}
 };

 showIdentityPhoto();const bindViews=()=>document.querySelectorAll('[data-view]').forEach(b=>b.onclick=()=>{
 if(!window.VideiraWorship.canLeave())return;openManagementSection(b.dataset.view);edit=null;memberForLeaderAccess=null;render();
});bindViews();
 if(view==='overview'){const filters=()=>({from:window.VideiraDashboard.startDate($('#dashboardPeriod').value),church:$('#dashboardChurch')?.value||''}),bindDashboard=()=>window.VideiraDashboard.bind($('#dashboardVisuals'),db,filters()),update=()=>{
  const birthdays=$('#birthdaysPanel');
  $('#dashboardVisuals').innerHTML=window.VideiraDashboard.visuals(db,filters(),true);
  $('#birthdaysPanel').replaceWith(birthdays);
  bindDashboard();bindViews();
 };bindDashboard();loadBirthdays($('#birthdaysPanel'));$('#dashboardPeriod').onchange=update;if($('#dashboardChurch'))$('#dashboardChurch').onchange=update}

 if(view==='discipleship')window.VideiraDiscipleship.mount($('#discipleshipPanel'),call,esc,discipleshipRoles.has(db.profile.role),db);
 if(view==='cell')bindCellFilters();
 if(view==='person'){
  const search=$('#memberSearch');
  const empty=$('#memberSearchEmpty');
  const normalize=normalizeSearch;
  const people=new Map(db.people.map(person=>[person.id,person]));
  const cells=new Map(db.cells.map(cell=>[cell.id,cell]));
  const entries=[...document.querySelectorAll('#workspace tbody tr')].map(row=>{
   const person=people.get(row.querySelector('[data-edit]').dataset.edit);
   const cell=cells.get(person.cell_id);
   const date=person.birth_date||'';
   const phone=person.phone||'';
   const fields=[person.full_name,cell?.name,person.category,person.baptized,person.marital_status,
    label(db.churches,cell?.church_id),label(db.networks,cell?.network_id),date,
    date.split('-').reverse().join('/'),phone];
   return {row,text:fields.map(normalize).join(' '),digits:phone.replace(/\D/g,'')};
  });
  const updateSearch=()=>{
   memberSearch=search.value;
   const query=normalize(memberSearch);
   const terms=query.split(/\s+/);
   const phoneQuery=/^[+()\d\s.-]+$/.test(query)?query.replace(/\D/g,''):'';
   for(const {row,text,digits} of entries){
    row.hidden=!terms.every(term=>text.includes(term))&&!(phoneQuery&&digits.includes(phoneQuery));
   }
   empty.hidden=!query||entries.some(({row})=>!row.hidden);
  };
  search.oninput=updateSearch;
  updateSearch();
  window.VideiraDashboard.personPhotos($('#workspace'),requestPersonPhoto)();
 }
 $('#logout').onclick=async()=>{try{await call('logout')}catch{}finally{clearSession();location.reload()}};document.querySelectorAll('[data-edit]').forEach(b=>b.onclick=()=>{edit=b.dataset.edit;render();$('#workspace').scrollIntoView({behavior:'smooth'})});if($('#cancelEdit'))$('#cancelEdit').onclick=()=>{edit=null;render()};
 if(view==='metric'){
  const dashboard=window.VideiraDashboard;
  document.title=(dashboard.metricTitle(db,metricKind)||'Indicador')+' · Igreja Videira';
  dashboard.mountMetric($('#metricPage'),db,metricKind,metricFilter,requestDirectoryPhoto, id => {
   if (!db.people.some(person => person.id === id && !person.leadership_member)) return;
   openManagementSection('person');
   edit = id;
   render();
   $('#entityForm').scrollIntoView({block:'start'});
   $('#entityForm [name=full_name]').focus({preventScroll:true});
  });
 }
 let auditPanel;if(view==='audit')auditPanel=window.VideiraMasterAudit.mount($('#masterAudit'),{call,db,onChanged:async()=>{await reload();return db},onOpen:(kind,id)=>openAuditRegistration(kind,id,()=>auditPanel.refresh())});
 if(view==='site')window.VideiraSiteEditor.mount($('#siteEditor'),{call,profile:db.profile,config:cfg,getSession:()=>session});
 if(view==='profile')window.VideiraProfile.mount($('#myProfile'),{call,resolvePhoto:async profile=>{if(profile.id!==db?.profile.id)return null;await showIdentityPhoto();return profile.id===db?.profile.id?identityPhotoState?.image?.src||null:null},onSaved:async()=>{await reload();render();status('Perfil atualizado.')},onPasswordChanged:()=>{clearSession();location.href='gestao.html?senha=alterada'}});
 const bindAccountEditors=()=>document.querySelectorAll('[data-account-edit]').forEach(button=>button.onclick=()=>window.VideiraAccountEditor.open({id:button.dataset.accountEdit,call,requestPhoto:requestLeadershipPhoto,churches:db.churches,networks:db.networks,
  regularCells:db.cells.filter(cell=>cell.active&&!cell.is_paused&&db.networks.some(network=>network.id===cell.network_id&&network.kind==='regular')),
  people:db.people,roles,updateRoleOptions,assignKidsSupervisorScope,selfId:db.profile.id,onSaved:async()=>{await reload();if(accountList?.isConnected){
  bindAccountPhotos=accountPhotoLoader();
  updateAccountFilters();
 }status('Conta atualizada.')},onReset:()=>status('Senha da conta redefinida.')}));
 const accountList=$('#linkedAccounts');
 const accountPhotoLoader=()=>window.VideiraDashboard.personPhotos(accountList,async id=>(await requestLeadershipPhoto(id)).photo||await cachedAvatar('linked:'+id,async ()=>(await call('linked_member_avatar',{id})).photo));
 let bindAccountPhotos=accountList&&db.profile.role==='master'?accountPhotoLoader():null;
 const updateAccountFilters=()=>{
  accountList.innerHTML=linkedAccountTable();
  $('#accountCount').textContent=linkedAccountCount();
  bindAccountEditors();
  bindAccountPhotos?.();
 };
 bindAccountEditors();
 bindAccountPhotos?.();
 if($('#accountSearch'))$('#accountSearch').oninput=e=>{accountSearch=e.target.value;updateAccountFilters()};
 if($('#accountRoleFilter'))$('#accountRoleFilter').onchange=e=>{accountRoleFilter=e.target.value;updateAccountFilters()};
 if($('#accountChurchFilter'))$('#accountChurchFilter').onchange=e=>{accountChurchFilter=e.target.value;updateAccountFilters()};
 const createMemberLeader=$('#createMemberLeader');
 if(createMemberLeader){
  const member=db.people.find(person=>person.id===edit);
  call('member_leader_links').then(links=>{
   if(!createMemberLeader.isConnected)return;
   if(Object.hasOwn(links,member.id)){
    const account=db.profiles.find(profile=>profile.id===links[member.id]);
    $('#memberLeaderStatus').textContent=account
     ? 'Conta vinculada: '+window.VideiraUsername.name(account)+' (@'+account.username+').'
     : 'Acesso de liderança já vinculado.';
    return;
   }
   createMemberLeader.hidden=false;
   createMemberLeader.onclick=()=>{
    if(busy)return;
    memberForLeaderAccess=member;
    openManagementSection('accounts');
    edit=null;
    render();
    $('#accountForm')?.scrollIntoView({block:'start'});
   };
  }).catch(()=>{
   if(createMemberLeader.isConnected)$('#memberLeaderStatus').textContent='Não foi possível consultar o vínculo de liderança.';
  });
 }
 if($('#accountForm')){
  const form=$('#accountForm');
  const photo=window.VideiraLeadershipPhoto.bind(form,()=>busy,requestLeadershipPhoto);
  const submit=form.querySelector('.actions.wide button');
  const networks=()=>{const role=form.elements.role.value,global=['master','supervisor','supervisora_kids'].includes(role),old=form.elements.network_id.value,church=form.elements.church_id.value,building=role==='predio',optional=role==='obreiro'||building||global;form.elements.church_id.parentElement.hidden=global;form.elements.network_id.parentElement.hidden=global||building;form.elements.church_id.disabled=global;form.elements.church_id.required=!global;form.elements.network_id.disabled=global||building;form.elements.network_id.required=!optional;form.elements.network_id.innerHTML=`<option value="">${global?'Todas as redes':optional?'Toda a igreja':'Selecione a rede'}</option>`+(global?'':(db.profile.role==='master'?db.networks:db.account_creation.networks).filter(n=>n.church_id===church&&(role!=='supervisora_kids'||n.kind==='kids')).map(n=>`<option value="${n.id}">${esc(n.name)}</option>`).join(''));if(!global&&Array.from(form.elements.network_id.options).some(option=>option.value===old))form.elements.network_id.value=old;$('#accountScope').textContent=role==='master'?'Master: acesso administrativo completo na organização, incluindo criação de contas.':role==='supervisor'?'Pastor Supervisor: acompanha todas as igrejas, redes e células da organização. Não cria contas Master.':role==='predio'?'Pastor de Prédio: gere todas as redes e células da igreja selecionada.':role==='supervisora_kids'?'Pastora Supervisora: acompanha as Redes Kids de todas as igrejas.':role==='pastor'?'Pastor de Rede: acompanha as células da rede selecionada.':role==='obreiro'?(db.networks.find(n=>n.id===form.elements.network_id.value)?.kind==='kids'?'Obreiro: acompanha somente a Rede Kids selecionada.':'Obreiro: acompanha as células da igreja selecionada.'):'Após criar o acesso, vincule esta pessoa como líder ou discipulador na aba Células. Até o vínculo, o painel ficará sem células.';};
  if(db.account_creation)form.elements.church_id.value=db.profile.church_id||'';
  const creationCell=form.elements.creation_cell_id;
  if(creationCell){
   const refreshCells=()=>{const old=creationCell.value;creationCell.innerHTML='<option value="">Selecione a célula</option>'+db.account_creation.cells.filter(c=>c.church_id===form.elements.church_id.value&&c.network_id===form.elements.network_id.value).map(c=>`<option value="${c.id}">${esc(c.name)}</option>`).join('');if(Array.from(creationCell.options).some(o=>o.value===old))creationCell.value=old;};
   form.elements.church_id.addEventListener('change',refreshCells);form.elements.network_id.addEventListener('change',refreshCells);
   form.addEventListener('focusin',refreshCells,{once:true});
  }
  const linkedMember=memberForLeaderAccess;
  if(linkedMember){
   form.elements.display_name.value=linkedMember.full_name;
   form.elements.display_name.readOnly=true;
   form.elements.birth_date.value=linkedMember.birth_date||'';
   form.elements.birth_date.readOnly=true;
   form.elements.role.value='lider';
   form.elements.church_id.value=db.cells.find(cell=>cell.id===linkedMember.cell_id)?.church_id||'';
   submit.textContent='Criar acesso de liderança';
  }
  if(linkedMember)form.elements.phone.value=linkedMember.phone||'';
  window.VideiraUsername.bind(form.elements.username);
  window.VideiraPhone.bind(form.elements.phone,{mobileOnly:true});
  const refreshNetworks=()=>{networks();updateRoleOptions(form);};
  form.elements.church_id.onchange=refreshNetworks;form.elements.role.onchange=refreshNetworks;form.elements.network_id.onchange=refreshNetworks;refreshNetworks();if(creationCell)form.elements.network_id.dispatchEvent(new Event('change'));
  form.onsubmit=async e=>{e.preventDefault();if(busy||photo.processing)return;if(form.elements.password.value!==form.elements.confirm_password.value)return status('As senhas não coincidem.',true);const data=Object.fromEntries(new FormData(form));delete data.confirm_password;data.card_name=data.username.trim().replace(/^@/,"").trim();data.username=window.VideiraUsername.login(data.card_name);if(!assignKidsSupervisorScope(data,null,form.elements.church_id.value))return status('Cadastre uma Rede Kids para criar uma Pastora Supervisora.',true);if(linkedMember)data.member_id=linkedMember.id;if(db.profile.role!=='master'&&db.account_creation&&photo.value)data.leadership_photo=photo.value;busy=true;submit.disabled=true;status('Criando cadastro e acesso…');let created;
   try{created=await call('create_account',data);let detailsFailed=false,photoFailed=false;
   if(db.profile.role==='master'&&(data.phone||data.card_name)){
    try{
     const account=await call('account_get',{id:created.id});
     await call('account_save',{...account,id:created.id,phone:data.phone,card_name:data.card_name});
    }catch{detailsFailed=true}
   }if(db.profile.role==='master'&&photo.value){try{await requestLeadershipPhoto(created.id,photo.value)}catch{photoFailed=true}}memberForLeaderAccess=null;form.reset();await reload();render();status(detailsFailed||photoFailed?`Conta criada. Abra Editar conta para salvar ${detailsFailed&&photoFailed?'o nome dos cartões, o telefone e a foto':detailsFailed?'o nome dos cartões e o telefone':'a foto'}.`:`Acesso ${created.username} criado. Para líderes e discipuladores, confira o vínculo na aba Células.`,detailsFailed||photoFailed)}catch(error){status(created?'O acesso foi criado, mas a lista não pôde ser atualizada. Recarregue e entre novamente antes de repetir o cadastro.':error.uncertain?'Não foi possível confirmar o resultado. Confira a lista e, se necessário, o Supabase antes de repetir o cadastro.':error.message,true);form.elements.password.value='';form.elements.confirm_password.value='';submit.disabled=false}finally{data.password='';busy=false}
  };
 }
 if($('#entityForm')){
  const form=$('#entityForm');
  if(view==='person')window.VideiraPhone.bind(form.elements.phone);
  if(edit){for(const name of (view==='cell'?['church_id','network_id']:view==='network'?['church_id']:[]))form.elements[name].disabled=true}
  if(view==='cell'){
   const updateScheduleRequirement=()=>{
    const required=form.elements.is_paused.value!=='true'&&!db.cells.find(c=>c.id===edit)?.meeting_schedule;
    form.elements.meeting_weekday.required=required;
    form.elements.meeting_time.required=required;
   };
   form.elements.is_paused.onchange=updateScheduleRequirement;
   updateScheduleRequirement();
   const links=()=>{const church=form.elements.church_id.value,network=form.elements.network_id.value;for(const [key,match] of [['leader_id',p=>['master','supervisor'].includes(p.role)||p.role==='predio'&&p.church_id===church||['lider','discipulador','pastor'].includes(p.role)&&p.church_id===church&&p.network_id===network],['discipler_id',p=>p.role==='discipulador'&&p.church_id===church&&p.network_id===network]]){const old=form.elements[key].value,choices=db.profiles.filter(p=>p.active&&match(p));form.elements[key].innerHTML='<option value="">A definir</option>'+choices.map(p=>`<option value="${p.id}">${esc(window.VideiraUsername.name(p))} · ${roles[p.role]}</option>`).join('');if(choices.some(p=>p.id===old))form.elements[key].value=old;}};
   if(!edit){if(db.churches.length===1)form.elements.church_id.value=db.churches[0].id;const update=()=>{const church=form.elements.church_id.value;form.elements.network_id.innerHTML='<option value="">Selecione</option>'+db.networks.filter(x=>x.church_id===church).map(x=>`<option value="${x.id}">${esc(x.name)}</option>`).join('');if(form.elements.network_id.options.length===2)form.elements.network_id.selectedIndex=1;links()};form.elements.church_id.onchange=update;update()}
   const statusOptions=()=>{const control=form.elements.is_paused,kids=db.networks.some(n=>n.id===form.elements.network_id.value&&n.kind==='kids'),old=control.value;control.innerHTML='<option value="false">Está acontecendo</option><option value="true">Não está acontecendo</option>'+(kids?'<option value="institutional">Institucional</option>':'');control.value=(old==='institutional'&&!kids)?'false':old;updateScheduleRequirement();};
   form.elements.church_id.addEventListener('change',statusOptions);form.elements.network_id.addEventListener('change',statusOptions);
   form.elements.network_id.onchange=links;links();statusOptions();
  }
  const memberPhoto=view==='person'?bindMemberPhoto(form,edit):null;if(view==='person')bindMemberCell(form);
  const locationControl=view==='cell'?window.VideiraLocation.bind(form,edit?db.cells.find(c=>c.id===edit):{}, {resolveMaps:url=>call('resolve_maps',{url})}):null;
  form.onsubmit=async e=>{e.preventDefault();if(busy)return;if(locationControl){status('Conferindo localização…');await locationControl.wait();if(!form.isConnected||busy)return;}const data=Object.fromEntries(new FormData(form));if(edit)data.id=edit;if(memberPhoto){
   if(memberPhoto.processing)return status('Aguarde a preparação da foto.',true);
   if(edit)data.original_cell_id=db.people.find(person=>person.id===edit).cell_id;
   if(memberPhoto.image)data.photo_base64=memberPhoto.image;
  }if(view==='cell'){data.is_institutional=data.is_paused==='institutional';if(data.is_institutional)data.is_paused='false';try{
   const previous=db.cells.find(c=>c.id===edit)?.meeting_schedule||'';
   if(data.is_paused==='true'&&!data.meeting_weekday&&!data.meeting_time){
    data.meeting_schedule=previous||null;
    delete data.meeting_weekday;
    delete data.meeting_time;
   }else data.meeting_schedule=window.VideiraWeekly.read(data,previous);
  }catch(e){return status(e.message,true)}}if(view==='cell'&&Boolean(data.latitude)!==Boolean(data.longitude))return status('Informe latitude e longitude juntas.',true);if(locationControl){Object.assign(data,locationControl.read());for(const k of ['postal_code','street','house_number','complement','neighborhood','city','state','legacy_address'])delete data[k];}save(view,data)};
 }
 if($('#meetingForm')){const form=$('#meetingForm'),entry=$('#meetingEntry'),cards=[...document.querySelectorAll('[data-meeting-cell]')];
  const trainee=$('#cellTrainee'),traineeSelect=$('#cellTraineeSelect'),traineeButton=$('#saveCellTrainee'),traineeStatus=$('#cellTraineeStatus');
  const showTrainee=cell=>{
   trainee.hidden=cell.is_institutional||cell.leader_id!==db.profile.id;
   traineeStatus.textContent='';
   traineeSelect.innerHTML='<option value="">Nenhum membro selecionado</option>'+
    db.people.filter(p=>p.cell_id===cell.id&&p.category==='Membro')
     .map(p=>`<option value="${esc(p.id)}">${esc(window.VideiraUsername.memberName(p,db.profiles))}</option>`).join('');
   traineeSelect.value=db.cell_trainees?.[cell.id]||'';
  };
  traineeButton.onclick=async()=>{
   if(busy||trainee.hidden)return;
   const id=form.elements.cell_id.value;
   busy=true;
   traineeButton.disabled=traineeSelect.disabled=true;
   traineeStatus.textContent='Salvando…';
   try{
    const saved=await call('cell_trainee',{cell_id:id,person_id:traineeSelect.value||null});
    db.cell_trainees??={};
    db.cell_trainees[id]=saved.person_id;
    traineeStatus.textContent=saved.person_id?'Líder em treinamento salvo.':'Seleção removida.';
   }catch(error){traineeStatus.textContent=error.message}
   finally{busy=false;traineeButton.disabled=traineeSelect.disabled=false}
  };
  const close=()=>{entry.hidden=true;form.reset();cards.forEach(b=>b.setAttribute('aria-pressed','false'))};
  cards.forEach(button=>button.onclick=()=>{const cell=meetingCells().find(c=>c.id===button.dataset.meetingCell);if(!cell||busy)return;form.reset();form.elements.cell_id.value=cell.id;showTrainee(cell);const suggested=window.VideiraWeekly.suggest(cell.meeting_schedule||'',db.meetings.filter(m=>m.cell_id===cell.id));form.elements.date.value=suggested.date;$('#changeMeetingDate').open=false;const showDate=()=>{$('#meetingDateDisplay').textContent=form.elements.date.value.split('-').reverse().join('/')||'Selecione a data'};showDate();form.elements.date.onchange=showDate;form.elements.date.min=suggested.min;form.elements.date.max=suggested.max;form.elements.date.setAttribute('aria-describedby','meetingDateHelp');$('#meetingDateHelp').textContent=suggested.message;$('#meetingCellTitle').textContent=cell.name;$('#meetingCellSchedule').textContent=cell.meeting_schedule||'Dia e horário ainda não informados';const people=db.people.filter(p=>p.cell_id===cell.id);$('#attendance').innerHTML=people.map(p=>`<label class="check"><input type="checkbox" name="present" value="${esc(p.id)}"><span class="attendance-avatar" data-person-photo="${esc(p.id)}" aria-hidden="true">${esc(personInitials(p.full_name))}</span><span>${esc(window.VideiraUsername.memberName(p,db.profiles))} <small>· ${esc(p.category)}</small></span></label>`).join('')||'<p>Cadastre as pessoas desta célula antes de fazer a chamada.</p>';if(cell.is_institutional)$('#attendance').innerHTML='<label>Número de crianças presentes<input type="number" name="institutional_count" min="0" max="2147483647" step="1" inputmode="numeric" required placeholder="Digite a quantidade"></label><p class="notice">Célula institucional: informe somente a quantidade de crianças presentes neste encontro.</p>';
 $('#saveMeeting').disabled=(!cell.is_institutional&&!people.length)||Boolean(suggested.min&&suggested.date<suggested.min);$('#markAll').disabled=!people.length;$('#markAll').hidden=Boolean(cell.is_institutional);cards.forEach(b=>b.setAttribute('aria-pressed',String(b===button)));entry.hidden=false;loadPersonPhotos($('#attendance'));$('#meetingCellTitle').setAttribute('tabindex','-1');$('#meetingCellTitle').focus();entry.scrollIntoView({behavior:matchMedia('(prefers-reduced-motion: reduce)').matches?'instant':'smooth',block:'start'})});
  $('#closeMeeting').onclick=()=>{if(busy)return;const selected=cards.find(b=>b.getAttribute('aria-pressed')==='true');close();selected?.focus()};
  $('#markAll').onclick=()=>form.querySelectorAll('[name=present]').forEach(x=>x.checked=true);
  form.onsubmit=e=>{e.preventDefault();if(busy)return;const id=form.elements.cell_id.value,cell=meetingCells().find(c=>c.id===id);if(!cell)return status('Selecione uma célula disponível para sua chamada.',true);if(!form.elements.date.value||form.elements.date.value<form.elements.date.min||form.elements.date.value>window.VideiraWeekly.today())return status('Confira a data: a chamada não pode ser futura, repetida ou anterior à última chamada.',true);
   if(cell.is_institutional){const raw=form.elements.institutional_count.value;if(!/^(0|[1-9][0-9]*)$/.test(raw)||!Number.isSafeInteger(Number(raw))||Number(raw)>2147483647)return status('Informe um número inteiro de crianças presentes, igual ou maior que zero.',true);return save('meeting',{cell_id:id,date:form.elements.date.value,attendance:{headcount:Number(raw)}})}
   const people=db.people.filter(p=>p.cell_id===id);if(!people.length)return status('Cadastre as pessoas desta célula antes de registrar o encontro.',true);const checked=new Set([...form.querySelectorAll('[name=present]:checked')].map(x=>x.value));save('meeting',{cell_id:id,date:form.elements.date.value,attendance:people.map(p=>({person_id:p.id,present:checked.has(p.id)}))});};
 }
 document.querySelectorAll('[data-call-archive]').forEach(button=>button.onclick=async()=>{if(busy)return;const restore=button.dataset.restore==='true';if(!confirm(restore?'Restaurar esta chamada nos relatórios?':'Excluir esta chamada dos relatórios? Você poderá restaurá-la em Chamadas excluídas.'))return;busy=true;button.disabled=true;try{await call('meeting_archive',{id:button.dataset.callArchive,restore});await reload();render();status(restore?'Chamada restaurada.':'Chamada excluída. Disponível em Chamadas excluídas.')}catch(e){status(e.message,true);button.disabled=false}finally{busy=false}});
 if(view==='worship')window.VideiraWorship.mountCall($('#worshipPanel'),db,call,{resolvePhoto:async id=>{const viewer=db.profile.id;const photo=await requestDirectoryPhoto(id,true);return db?.profile.id===viewer?photo:null}});
 if(view==='reports')window.VideiraWorship.mountReports($('#personReports'),db,call,esc);
}
async function save(action,data){busy=true;document.querySelectorAll('form button').forEach(b=>b.disabled=true);status('Salvando cadastro…');try{const result=await call(action,data);
 if(action==='person')avatarRequests.clear();
 if(action==='cell'){
  try{localStorage.setItem('videira-public-cells-changed',String(Date.now()))}catch{}
 }
 await reload();edit=null;render();status(action==='meeting'?`Encontro salvo. ${result.present} presente(s).`:'Cadastro salvo.')}catch(e){status(e.message,true);document.querySelectorAll('form button').forEach(b=>b.disabled=false)}finally{busy=false}}
if(new URLSearchParams(location.search).get('senha')==='alterada'){$('#message').textContent='Senha alterada. Entre novamente.';$('#message').style.color='#28644c'}
const loginForm=$('#loginReal');
const loginButton=loginForm.querySelector('button');
loginForm.onsubmit=async event=>{
 event.preventDefault();
 if(busy)return;
 busy=true;
 loginButton.disabled=true;
 status('Conectando…');
 const {username,password}=Object.fromEntries(new FormData(loginForm));
 const remember=loginForm.elements.remember.checked;
 try{
  const tokens=await call('login',{username:window.VideiraUsername.login(username),password});
  clearSession();
  sessionStore=remember?localStorage:sessionStorage;
  saveTokens(tokens);
  await reload();
  // Keep the submitted fields intact until navigation so password managers
  // can recognize a successful sign-in. Only session tokens are persisted.
  const destination=new URL(location.href);
  destination.searchParams.delete('senha');
  location.replace(destination.href);
 }catch(error){
  clearSession();
  status(error.message,true);
  loginForm.elements.password.value='';
  loginButton.disabled=false;
 }finally{busy=false}
};

async function restoreSession(){
 if(new URLSearchParams(location.search).get('senha')==='alterada'){clearSession();return}
 session=readSession(sessionStorage)||readSession(localStorage);
 if(!session){document.documentElement.classList.remove('restoring-management');return}
 sessionStore=readSession(sessionStorage)?sessionStorage:localStorage;
 busy=true;
 loginButton.disabled=true;
 status('Restaurando sessão…');
 try{await reload();render()}catch(error){
  if(error.status===401)clearSession();
  status(error.message,true);
  loginButton.disabled=false;
 }finally{busy=false;document.documentElement.classList.remove('restoring-management')}
}

window.addEventListener('storage',event=>{
 if(event.key!==sessionKey||sessionStore!==localStorage)return;
 const saved=readSession(localStorage);
 if(!saved||saved.local_id!==session?.local_id)location.reload();
});
window.addEventListener('pageshow',event=>{
 if(event.persisted&&sessionStore&&!readSession(sessionStore))location.reload();
});
restoreSession();
})();

