'use strict';
window.VideiraAccountEditor=(()=>{
 const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
 async function open({id,call,requestPhoto,churches,networks,regularCells,people,roles,updateRoleOptions,assignKidsSupervisorScope,selfId,onSaved,onReset}){
  const dialog=document.createElement('dialog');dialog.className='account-editor';dialog.innerHTML='<p>Carregando conta…</p>';document.body.append(dialog);dialog.showModal();dialog.addEventListener('close',()=>dialog.remove(),{once:true});let account;
  try{account=await call('account_get',{id})}catch(e){dialog.innerHTML='<p>'+esc(e.message)+'</p><button type="button">Fechar</button>';dialog.querySelector('button').onclick=()=>dialog.close();return}if(!dialog.isConnected)return;
  const delegated=account.delegated_edit===true;
  const photoRequest=delegated?(photoId)=>call('leader_account',{p_action:'photo',p_data:{id:photoId}}):requestPhoto;
  const field=(name,title,value='',type='text',extra='',labelAttrs='')=>`<label${labelAttrs}>${title}<input name="${name}" type="${type}" value="${esc(value)}" ${extra}></label>`;
  dialog.innerHTML=`<div class="account-editor-head"><div><h2>Editar conta</h2><p>${esc(window.VideiraUsername.name(account))} · @${esc(account.username)}</p></div><button type="button" class="secondary" id="closeAccountEditor">Fechar</button></div><form id="editAccountForm" class="gridform">${window.VideiraLeadershipPhoto.field()}${field('display_name','Nome completo',account.display_name,'text','required maxlength="180"')}${field('username','Nome de usuário',account.card_name||account.username,'text','required maxlength="80" autocapitalize="none"')}${field('phone','Telefone celular (opcional)',account.phone,'tel',window.VideiraPhone.attributes)}${field('birth_date','Data de nascimento (opcional)',account.birth_date,'date','autocomplete="bday"')}${field('contact_email','E-mail de contato (opcional)',account.contact_email,'email','maxlength="254"')}<label>Função<select name="role" required ${id===selfId?'disabled':''}>${Object.hasOwn(roles,account.role)?'':'<option value="" selected disabled>Selecione a função</option>'}${Object.entries(roles).map(([role,title])=>`<option value="${esc(role)}" ${role===account.role?'selected':''}>${esc(title)}</option>`).join('')}</select></label><label id="editAccountChurch">Igreja<select name="church_id"><option value="">Selecione</option>${churches.map(c=>`<option value="${c.id}" ${c.id===account.church_id?'selected':''}>${esc(c.name)}</option>`).join('')}</select></label><label id="editAccountNetwork">Rede<select name="network_id"></select></label><p class="notice wide" id="editKidsScope" hidden>Acompanha as Redes Kids de todas as igrejas.</p><label class="account-active">Conta ativa<input name="active" type="checkbox" ${account.active?'checked':''} ${id===selfId?'disabled':''}></label><p class="notice wide">Alterar o nome de usuário muda o próximo login. Se houver células vinculadas, revise os vínculos antes de mudar função, igreja ou rede. O e-mail informado aqui é de contato.</p><div class="actions wide"><button>Salvar alterações da conta</button></div></form><p id="editAccountMessage" role="status" aria-live="polite"></p>${!delegated&&id!==selfId?`<section class="account-password-section"><h3>Redefinir senha desta conta</h3><p>Confirme sua senha Master e defina a nova senha. Entregue a nova senha à pessoa por um meio privado.</p><form id="resetAccountPassword" class="gridform">${field('master_password','Sua senha Master atual','','password','required autocomplete="current-password" maxlength="1024"')}${field('new_password','Nova senha da conta','','password','required minlength="8" maxlength="128" autocomplete="new-password"',' style="grid-column-start:1"')}${field('confirm_password','Confirme a nova senha','','password','required minlength="8" maxlength="128" autocomplete="new-password"')}<div class="actions wide"><button>Redefinir senha desta conta</button></div></form><p id="resetAccountMessage" role="status" aria-live="polite"></p></section>`:(delegated?'':'<p class="notice">Para trocar sua própria senha, use a aba Meu perfil.</p>')}`;
  if(!delegated&&id!==selfId){
 const remove=document.createElement('button');remove.type='button';remove.className='secondary';remove.textContent='Excluir cadastro';
 dialog.querySelector('#editAccountForm .actions').append(remove);
 remove.onclick=async()=>{if(!confirm('Excluir esta conta e sua participação como membro? O acesso será bloqueado e o cadastro poderá ser restaurado.'))return;remove.disabled=true;try{await call('registration_archive',{p_kind:'profile',p_id:id});await onSaved();dialog.close()}catch(e){dialog.querySelector('#editAccountMessage').textContent=e.message;remove.disabled=false}};
 }
 dialog.querySelector('#closeAccountEditor').onclick=()=>dialog.close();const form=dialog.querySelector('#editAccountForm'),message=dialog.querySelector('#editAccountMessage');let saving=false;
  window.VideiraUsername.bind(form.elements.username);
  window.VideiraPhone.bind(form.elements.phone,{mobileOnly:true});
  const photo=window.VideiraLeadershipPhoto.bind(form,()=>saving,photoRequest,id);
  const saveButton=form.querySelector('.actions.wide button');
  const links=()=>{const building=form.elements.role.value==='predio',global=['master','supervisor','supervisora_kids'].includes(form.elements.role.value),old=form.elements.network_id.value||account.network_id,church=form.elements.church_id.value;dialog.querySelector('#editKidsScope').hidden=form.elements.role.value!=='supervisora_kids';dialog.querySelector('#editAccountChurch').hidden=global;dialog.querySelector('#editAccountNetwork').hidden=global||building;form.elements.church_id.required=!global;form.elements.church_id.disabled=global;form.elements.network_id.disabled=global||building;form.elements.network_id.required=!global&&!building&&form.elements.role.value!=='obreiro';form.elements.network_id.innerHTML='<option value="">'+(global?'Todas as redes':'Selecione')+'</option>'+networks.filter(n=>n.church_id===church&&(form.elements.role.value!=='supervisora_kids'||n.kind==='kids')).map(n=>`<option value="${n.id}" ${n.id===old?'selected':''}>${esc(n.name)}</option>`).join('')};form.elements.role.onchange=links;form.elements.church_id.onchange=links;links();
  if(delegated){for(const key of ['role','church_id','network_id','active'])form.elements[key].disabled=true;form.querySelector('.notice.wide').textContent='Edite os dados pessoais e a foto deste cadastro. Função, igreja, rede e situação de acesso permanecem as cadastradas.';}
  updateRoleOptions?.(form);
  for(const key of ['role','church_id','network_id'])form.elements[key].addEventListener('change',()=>updateRoleOptions?.(form));
  form.onsubmit=async e=>{e.preventDefault();if(saving||photo.processing)return;saving=true;saveButton.disabled=true;message.textContent='Salvando alterações…';const data=Object.fromEntries(new FormData(form));data.card_name=data.username.trim().replace(/^@/,"").trim();data.username=window.VideiraUsername.login(data.card_name);if(!account.card_name&&data.card_name===account.username)delete data.card_name;data.id=id;data.active=form.elements.active.checked;if(id===selfId)data.role=account.role;if(delegated){for(const key of ['role','church_id','network_id','active'])data[key]=account[key];if(photo.value!==undefined)data.leadership_photo=photo.value;}try{if(!assignKidsSupervisorScope(data,account.network_id,form.elements.church_id.value))throw Error('Cadastre uma Rede Kids para salvar a Pastora Supervisora.');await call('account_save',data);if(!delegated&&photo.value!==undefined)await requestPhoto(id,photo.value);await onSaved();dialog.close()}catch(error){message.textContent=error.message;saveButton.disabled=false}finally{saving=false}};
  if(!delegated&&account.active && regularCells.length){
   const membership=document.createElement('section');
   membership.className='account-password-section';
   membership.innerHTML=`<h3>Participação como membro</h3>
    <p>Para quem lidera mais de uma célula regular, a inscrição nas próprias células fica na que tiver menos membros.</p>
    <form class="gridform">
     <label>Célula regular<select name="cell_id" required><option value="">Selecione</option>${regularCells.map(cell=>`<option value="${esc(cell.id)}">${esc(cell.name)}</option>`).join('')}</select></label>
     <label hidden>Cadastro nesta célula<select name="member_id" disabled></select></label>
     <div class="actions wide"><button disabled>Inscrever como membro</button></div>
    </form><p role="status" aria-live="polite"></p>`;
   message.after(membership);
   const enrollment=membership.querySelector('form');
   const feedback=membership.querySelector('[role=status]');
   const cellField=enrollment.elements.cell_id;
   const memberField=enrollment.elements.member_id;
   const button=enrollment.querySelector('button');
   const key=name=>name.normalize('NFD').replace(/\p{M}/gu,'').trim().toLowerCase();
   call('member_leader_links').then(links=>{
    if(!membership.isConnected)return;
    const current=people.find(person=>person.active&&person.category==='Membro'&&links[person.id]===id&&regularCells.some(cell=>cell.id===person.cell_id));
    cellField.value=current?.cell_id||'';
    button.textContent=current?'Atualizar célula de membro':'Inscrever como membro';
    function updateChoices(){
     const options=current?[]:people.filter(person=>person.active&&person.category==='Membro'&&person.cell_id===cellField.value&&!links[person.id]&&key(person.full_name)===key(account.display_name));
     memberField.innerHTML='<option value="">Criar cadastro de membro</option>'+options.map(person=>`<option value="${esc(person.id)}">${esc(person.full_name)}</option>`).join('');
     memberField.closest('label').hidden=!options.length;
     memberField.disabled=!options.length;
     if(options.length===1)memberField.value=options[0].id;
     button.disabled=!cellField.value;
    }
    cellField.onchange=updateChoices;
    updateChoices();
    enrollment.onsubmit=async event=>{
     event.preventDefault();
     if(saving||!cellField.value)return;
     saving=true;
     button.disabled=true;
     try{
      await call('enroll_regular_leader',{p_profile_id:id,p_cell_id:cellField.value,p_member_id:memberField.value||null});
      await onSaved();
      dialog.close();
     }catch(error){
      feedback.textContent=error.message;
      button.disabled=false;
     }finally{saving=false}
    };
   }).catch(error=>{feedback.textContent=error.message});
  }
  const reset=dialog.querySelector('#resetAccountPassword');if(reset){let resetting=false;const notice=dialog.querySelector('#resetAccountMessage');reset.onsubmit=async e=>{e.preventDefault();if(resetting)return;const data=Object.fromEntries(new FormData(reset));if(data.new_password!==data.confirm_password)return notice.textContent='As novas senhas não coincidem.';resetting=true;reset.querySelector('button').disabled=true;notice.textContent='Redefinindo senha…';try{await call('account_reset_password',{id,master_password:data.master_password,new_password:data.new_password});reset.reset();notice.textContent='Senha redefinida com sucesso.';onReset?.()}catch(error){notice.textContent=error.message;reset.reset()}finally{data.master_password=data.new_password=data.confirm_password='';resetting=false;reset.querySelector('button').disabled=false}}}
 }
 return {open};
})();
