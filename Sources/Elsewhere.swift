import Foundation

// MARK: - names of buttons in other languages

/// What sends, deletes, pays or ends the session, as buttons say it in other languages than English. A name is not looked up but
/// read: `cut` makes words of it, `lexicon` knows for each language the verbs that matter, in the forms buttons use, and the words
/// that can stand beside them, and `judge` goes by the verb the name is about and by what it is done to. “An Tom senden” sends,
/// “Senden abbrechen”, “Nicht senden” and “Gesendet” do not; “Alle Filter löschen” loses nothing.
/// Only constants, so any thread may ask.
enum Elsewhere {
    /// What a word can be; one word can be several things at once.
    private enum W: UInt64, CaseIterable {
        // Verbs. Alone or with an object: these do it.
        case send, del, buy, pay, out
        case off            // … only alone or with the computer: “Kamera ausschalten” does not
        case book           // … only alone or with “now”: “Flug buchen” looks for one
        case empty          // … only alone or with something that is lost then: “Warenkorb leeren” is harmless
        // These do it only to certain things, or “now”, or for a price.
        case share, sub, fund, clear, cancel, conf, start, leave, end, put, swap, reset, plan
        // These do no harm, whatever they are done to. (`go` as the first word is enough: “Weiter zum Bezahlen”.)
        case keep, open, go, allow
        // Things.
        case order, paid, visit, request, abo, account, trash, group, session, money, edits, mac, file, data, factory, call
        case erasure, dispatch      // the deed as a noun: “Löschung bestätigen”, “Programmer l’envoi”
        case light                  // nobody misses it: filters, a search, a selection, formatting
        case aside                  // sent to nobody in particular (feedback, a copy), or to the back of a drawing
        case feed, brand, noun
        case tail                   // makes a thing of the verb before it: 支付方式, 결제 수단
        // Small words.
        case not, without, and, or, now, later, again, to, with, near, free, fill, scope
        case talk                   // a question, a sentence, something that has already happened
        case shy                    // also an English word or a name: counts only alone, or beside other words of its language
        var bit: UInt64 { 1 << rawValue }
    }
    /// Where the verb stands that a name is about: in front (nothing unknown before it; in the north a “not” comes after it), at the end, at the end with nothing unknown behind it, anywhere.
    private enum Order { case first, north, last, tight, any }

    /// `word*` any ending, `*word` any beginning, `two_words`, `!köp` only with its accents, `@ring` only on a Mac that speaks the language (there “Ring Erik”
    /// is a call, elsewhere it could be a “Ring Light”).
    private static let lexicon: [(Order, String)] = [
        // What is called the same everywhere
        (.first, """
        brand paypal apple_pay google_pay amazon_pay samsung_pay shop_pay klarna twint
        fill app apps
        mac mac macbook imac pc computer sd microsd
        mac+noun iphone ipad
        light menu
        noun+data password passwords passcode
        noun mac_address wi_fi wifi
        light+aside dock
        abo premium
        """),
        // German
        (.last, """
        send senden sende absenden abschicken schicken schicke verschicken versenden einsenden zusenden übersenden übermitteln posten veröffentlichen publizieren twittern tweeten retweeten reposten einreichen anrufen zurückrufen einladen live_gehen veröffentliche versende verschicke übermittle publiziere twittere rufe…an rufen…an ruf…an schicke…ab schick…ab reiche…ein reichen…ein lade_freunde_ein lade_deine_freunde_ein laden_sie_freunde_ein
        del löschen lösche entfernen entferne verwerfen verwerfe wegwerfen deinstallieren überschreiben kündigen stornieren vernichten kauf_widerrufen kauf_stornieren bestellung_widerrufen kündige storniere deinstalliere überschreibe vernichte wirf…weg werfe…weg leere_den_papierkorb leere_papierkorb
        buy kaufen !kaufe erwerben bestellen bestelle vorbestellen nachbestellen sofortkauf
        pay zahlen zahle bezahlen bezahle begleichen überweisen überweise spenden einzahlen auszahlen gebot_abgeben jetzt_bieten höchstgebot_abgeben spende_tätigen spende_jetzt begleiche
        out abmelden ausloggen melden…ab melde…ab loggen…aus logge…aus
        off neustarten neu_starten neustart ausschalten herunterfahren runterfahren logout starten…neu starte…neu fahren…herunter fahre…herunter schalten…aus schalte…aus fahr…herunter schalt…aus
        book buchen buche reservieren reserviere
        share teilen
        sub abonnieren abonniere mieten miete leihen ausleihen upgraden upgrade verlängern freischalten beitreten verlängere
        fund aufladen hinzufügen anfordern abheben senden geben verschenken zurückziehen unterstützen unterstütze lade…auf laden…auf fordere…an fordern…an hebe…ab heben…ab
        empty leeren entleeren
        clear bereinigen säubern
        cancel abbrechen abbestellen widerrufen annullieren absagen zurückziehen widerrufe annulliere bestelle…ab bestellen…ab
        conf abschließen bestätigen aufgeben ausführen durchführen freigeben tätigen vornehmen erteilen autorisieren auslösen fertigstellen platzieren tun leisten genehmigen genehmige schließe…ab schließen…ab geben…auf führe…aus führen…aus
        start starten beginnen
        leave verlassen austreten verlasse
        end beenden schließen deaktivieren auflösen beende schließe deaktiviere
        put legen verschieben bewegen werfen verschiebe bewege lege
        swap ersetzen ersetze
        reset zurücksetzen formatieren formatiere setze…zurück setzen…zurück
        plan planen
        keep sichern sichere speichern speichere behalten beibehalten aufbewahren
        open rückgängig rückgängig_machen zurückholen zurücknehmen installation aktiviere erstelle
        open öffnen anzeigen ansehen anschauen zeigen bearbeiten verwalten ändern anpassen auswählen wählen suchen durchsuchen abrufen finden zustimmen einwilligen prüfen überprüfen verfolgen herunterladen laden hochladen drucken kopieren einfügen exportieren importieren erstellen konfigurieren einrichten aktualisieren anmelden einloggen registrieren eingeben lesen vorlesen markieren sortieren filtern weiterleiten antworten beantworten ablehnen verknüpfen verbinden trennen vergleichen folgen entfolgen einkaufen fortsetzen fortfahren gehen wechseln akzeptieren annehmen stoppen anhalten ausblenden einblenden aktivieren umbenennen duplizieren archivieren blockieren melden stummschalten erinnern testen ausprobieren installieren fragen nachfragen warnen einlösen machen aufheben sperren entsperren übertragen synchronisieren vergessen helfen aufnehmen bewertung_abgeben rezension_abgeben feedback_abgeben meinung_abgeben
        go weiter zurück gehe fortfahren
        allow erlauben zulassen genehmigen gestatten vertrauen vertraue nicht_erneut_fragen nicht_mehr_fragen nicht_mehr_nachfragen trotzdem_fortfahren trotzdem_ausführen plan_genehmigen plan_akzeptieren berechtigungen_umgehen
        order bestellung *bestellung buchung *buchung reservierung *reservierung order
        paid gebühr *gebühr rate raten miete zahlung *zahlung kauf *kauf überweisung *überweisung transaktion lastschrift spende auftrag *auftrag trinkgeld aufladung gebot höchstgebot maximalgebot
        visit termin fahrt reise flug plan *termin sprechstunde
        abo abo *abo abos abonnement *abonnement mitgliedschaft *mitgliedschaft vertrag *vertrag verträge tarif
        account konto *konto konten account *account accounts profil
        trash papierkorb
        trash+to in_den_papierkorb in_papierkorb
        group gruppe *gruppe kanal server team community gruppenchat *chat unterhaltung konversation
        session sitzung sitzungen session sessions geräten geräte
        money geld guthaben betrag *betrag
        edits änderungen entwurf entwürfe
        mac rechner system gerät festplatte laufwerk datenträger usb_stick speicherkarte sd_karte partition speicherstick externe_festplatte
        abo probemonat probezeitraum testphase testzeitraum gratismonat testmonat probewoche testversion probeversion testabo probeabo
        file datei dateien objekt objekte vorhandene vorhandenes
        data verlauf *verlauf anrufliste daten *daten cache cookies *cookies chat chats protokoll speicher speicherinhalt postfach nachrichten inhalte festplatte volume
        factory einstellungen
        erasure löschung kündigung stornierung entfernung widerruf widerrufs
        dispatch versand
        call anruf *anruf livestream liveübertragung live_übertragung videochat übertragung
        light filter *filter suche such* eingabe eingaben auswahl markierung* hervorhebung* formatierung* *formatierung format formate hintergrund *hintergrund textfeld text texteingabe feld zoom schatten rahmen stil effekt* reaktion* favoriten *favoriten blockierung menü rauschen fett fettdruck kursiv unterstreichung* unterstrichen durchstreichung* durchgestrichen einzug *einzug seitenumbruch* zeilenumbruch* animation* übergang übergänge sortierung* gruppierung* gefällt_mir mitteilung* benachrichtigung* fixierung* stummschaltung* abzeichen mitteilungen benachrichtigungen flagge stern häkchen haken farbe untertitel lupe stecknadel geteilte_ansicht wasserzeichen anmeldung_automatisch automatische_anmeldung favorit
        aside feedback rückmeldung kopie diagnosedaten nutzungsdaten code codes mir mich
        aside hintergrund vordergrund hinten vorne rückwärts
        feed newsletter podcast podcasts kanal kalender feed
        tail optionen einstellung verlauf
        not nicht nie niemals kein keine keinen
        without ohne
        and und
        or oder
        now jetzt sofort gleich direkt zahlungspflichtig kostenpflichtig verbindlich
        later später bevor
        again nochmal nochmals erneut wieder noch_einmal
        to zu zur zum beim vom
        with mit per als
        free kostenlos kostenlosen kostenlose gratis
        talk wie warum wieso weshalb was wann wer wo welche welcher welches möchten möchtest willst wollen kannst können könnt sollen soll müssen muss ist sind war wurde wurden wird werden hat haben hast möglich verfügbar unterstützt fehlgeschlagen erfolgreich abgeschlossen erforderlich läuft du wir man darf möchte empfangen verkaufen vor_dem automatisch bitte_warten
        near von aus an auf in im am für bei nach über
        fill alle alles allen aller die der das den dem des ein eine einen einem einer diese diesen dieser dieses dies mein meine meinen meinem meiner dein deine deinen ihr ihre ihren ihrem nur auch trotzdem hier endgültig dauerhaft unwiderruflich vollständig ja bitte mich mir ganz gesamte gesamten gesamter komplett ausgewählte ausgewählten ausgewähltes neu neue neuen neuer überall ich ich_möchte ich_will es sie um statt mitglied mehr diesem
        scope immer einmal zugriff vollen volle vollem app verwenden verwendung nutzung während monat stunde tag sitzung mal website seite diesmal dieses_mal chat projekt mitteilungen benachrichtigungen kamera mikrofon standort fotos kontakte ordner ausnahmsweise jedes_mal für_diese_sitzung in_dieser_sitzung
        noun startseite nachricht nachrichten antwort mail mails foto fotos video videos bild bilder kontakt kontakte kamera mikrofon bildschirm ton link liste seite name notiz notizen kommentar beitrag karte karten kasse wallet einladung wissen ring anzeige zahlen_und_fakten zahlen_daten_fakten mac_adresse fenster fakten fotografie fotografien
        reset+open wiederherstellen
        factory+erasure werkseinstellungen werkszustand auslieferungszustand werksreset
        paid+request rechnung *rechnung rechnungen
        send+conf abgeben
        noun+data passwort kennwort passwörter kennwörter zugangsdaten anmeldedaten
        light+aside seitenleiste menüleiste symbolleiste werkzeugleiste taskleiste
        request antrag bewerbung antrags
        send+noun kommentieren
        data+aside spam junk unerwünschte_werbung
        tail+noun einrichtung konfiguration
        """),
        // French
        (.first, """
        send envoyer envoyez renvoyer renvoyez réenvoyer transmettre publier publiez republier tweeter retweeter soumettre soumettez appeler appelez rappeler inviter invitez téléphoner passer_un_appel déposer_ma_candidature déposer_votre_candidature déposer_une_candidature remettre_le_devoir rendre_le_devoir remettre_mon_devoir réinviter passer_en_direct envoie publie appelle poursuivre_l_envoi continuer_l_envoi reposter repostez postez expédier expédiez transmettez retweetez téléphonez republiez soumets transmets
        send+shy poster
        del supprimer supprimez effacer effacez retirer retirez enlever désinstaller écraser abandonner jeter détruire résilier éliminer éliminez supprime efface enlève désinstalle se_rétracter me_rétracter enlevez désinstallez jetez jette écrasez écrase détruisez résiliez résilie abandonnez @retire
        buy acheter achetez commandez précommander je_commande j_achète achat_immédiat achète pré_commander précommandez
        pay payer payez je_paie je_paye je_donne donner_maintenant enchérir placer_une_enchère recharger_mon_compte recharger_le_compte paie paye enchérissez exécuter_le_virement exécuter_le_paiement
        buy+shy commander
        out se_déconnecter déconnectez_vous me_déconnecter déconnecte_toi
        off éteindre redémarrer redémarrez déconnexion éteignez éteins redémarre
        book réserver réservez
        share partager partagez
        sub abonner abonnez abonne louer souscrire renouveler prolonger débloquer adhérer louez souscrivez renouvelez prolongez débloquez adhérez
        fund recharger ajouter approvisionner alimenter demander donner verser retirer déposer transférer transférez contribuer contribuez rembourser remboursez soutenir soutenez rechargez ajoutez donnez versez demandez déposez
        empty vider videz
        clear nettoyer purger nettoyez purgez
        cancel annuler annulez ignorer annule renoncer se_rétracter renoncez ignorez
        conf régler réglez passer passez valider validez valide confirmer confirmez finaliser finalisez effectuer effectuez faire faites réaliser terminer terminez compléter conclure autoriser approuver signer déposer réalisez complétez concluez approuvez signez déposez
        start commencer commencez démarrer démarrez lancer débuter diffuser
        leave quitter exclure quittez excluez
        end fermer terminer désactiver clôturer déconnecter fermez terminez désactivez clôturez déconnectez
        put mettre placer déplacer
        swap remplacer remplacez
        reset réinitialiser rétablir formater réinitialisez rétablissez formatez
        plan programmer planifier
        keep enregistrer sauvegarder conserver garder enregistre
        open récupérer jeter_un_coup_d_œil jeter_un_œil sélectionnez créez
        open ouvrir voir afficher consulter modifier gérer changer sélectionner choisir rechercher chercher trouver vérifier suivre télécharger imprimer copier coller exporter importer créer configurer mettre_à_jour mettre_à_l_arrière_plan mettre_au_premier_plan mettre_de_côté actualiser se_connecter connecter inscrire saisir lire marquer trier filtrer répondre refuser lier associer comparer accéder renommer dupliquer archiver bloquer signaler couper essayer tester installer accepter rejoindre découvrir obtenir me_rappeler tout_effacer effacer_tout se_déconnecter_du_réseau se_déconnecter_du_serveur se_déconnecter_du_vpn se_déconnecter_du_wi_fi transférer transférez me_le_rappeler faire_un_essai demander_de_l_aide demander_l_aide
        go aller continuer poursuivre procéder retour retourner revenir passer_à passer_au passez_à passez_au
        allow autoriser autorisez approuver faire_confiance se_fier ne_plus_demander ne_plus_me_demander continuer_quand_même exécuter_quand_même approuver_le_plan accepter_le_plan
        order commande réservation
        paid achat paiement virement don transaction versement prélèvement règlement pourboire enchère
        visit rendez_vous course trajet voyage vol forfait plan inscription rdv consultation créneau
        abo abonnement adhésion contrat forfait
        account compte comptes profil
        trash corbeille poubelle
        group groupe canal serveur équipe communauté conversation discussion participant participants membre membres
        session session sessions appareils utilisateur utilisateurs
        money argent fonds solde
        edits modifications changements brouillon brouillons publication
        mac ordinateur appareil système carte_sd disque carte_mémoire disque_dur partition clé_usb disque_externe
        abo essai période_d_essai mois_gratuit
        file fichier fichiers existant existants
        data historique données cache cookies discussion conversation journal messages navigation contenu disque
        factory paramètres réglages mode_de_paiement modes_de_paiement moyen_de_paiement moyens_de_paiement
        erasure suppression résiliation annulation effacement rétractation
        dispatch envoi déclaration
        call appel appel_vidéo visioconférence direct diffusion
        light filtre* recherche recherches sélection mise_en_forme formatage format texte arrière_plan fond saisie champ surlignage style bordure ombre zoom réaction sous_titres drapeau bruit recherche* gras italique soulignement souligné !barré retrait_des_lignes retraits animation animations transition transitions effet effets saut tri tris j_aime notification notifications regroupement épingle badge badges mention_j_aime étoile coche couleur sous_titre reconnaissance écoute ouverture_de_session résultats_de_recherche résultats_de_la_recherche termes_de_recherche terme_de_recherche critères_de_recherche critère_de_recherche image_de_fond image_d_arrière_plan photo_de_fond indentation espacement interligne
        aside commentaires remarques feedback copie données_de_diagnostic code codes moi
        aside arrière avant premier_plan diagnostic gauche droite
        feed newsletter podcast chaîne flux infolettre lettre_d_information
        tail options moyen mode méthode coordonnées information name details
        not ne ne_pas pas jamais
        without sans
        and et
        or ou
        now maintenant immédiatement tout_de_suite dès_maintenant obligation_de_paiement obligation_de_payer
        later plus_tard ultérieurement automatiquement
        again à_nouveau de_nouveau encore
        to à au aux vers pour
        with avec par via
        free gratuitement gratuit
        talk comment pourquoi quand quoi quel quelle quels quelles qui !où voulez veux souhaitez avez êtes est sont peut pouvez vouloir oublié échec échoué réussi récemment avant_de automatiquement que
        fill le la les l un une des de du d tout tous toutes toute ce cet cette ces c m oui non s se je j vous moi définitivement en dans sur quand_même cet_article obligation n uniquement seulement même chez me ne…que n…que ne…qu n…qu
        scope toujours fois lorsque app active accès complet pendant mois heure session jour utilisation utilise cette_fois site notifications caméra micro photos contacts localisation dossier est est_active seule
        noun message messages mail email réponse invitation photo photos vidéo image fichier caméra micro écran lien liste page nom note notes contact contacts commentaire carte cartes accueil wallet panier demande mon ma mes votre vos notre nos ton ta tes commande_universelle commande_vocale adresse_mac fenêtre photographie photographies
        trash+to à_la_corbeille vers_la_corbeille dans_la_corbeille
        reset+open restaurer restaurez
        factory+erasure usine
        start+open activer activez
        request demande demandes candidature
        talk+tail échec échoué échouée réussi réussie impossible refusé refusée effectué effectuée terminé terminée
        noun+data mot_de_passe mots_de_passe identifiants
        light+aside favoris de_la_sélection barre_latérale barre_des_menus barre_d_outils barre_de_menus barre_des_tâches préférés préférées
        later+near avant_de avant_d avant_la avant_le avant_l avant_que
        off+noun extinction
        paid+request offre
        data+aside spam spams indésirables pourriels pourriel
        tail+noun configuration
        """),
        // Spanish
        (.first, """
        send enviar envía envíe mandar publicar postear postea twittear tuitear retuitear llamar volver_a_llamar invitar invita remitir hacer_una_llamada realizar_llamada !publica llama_ahora llama_ya llama_al enviá presentar_solicitud presentar_la_solicitud entregar_tarea entregar_la_tarea entregar_trabajo entregar_actividad repostear repostea publique_su publique_un publique_una devolver_la_llamada devolver_llamada reenviar_solicitud reenviar_la_solicitud reenviar_como_sms manda mande mandá llame !llamá !publicá @publique twittea invitá
        del eliminar elimina elimine borrar borra borre quitar quita suprimir suprime desinstalar desinstala sobrescribir remover eliminá borrá dar_de_baja retirar_solicitud retirar_la_solicitud retirar_mi_solicitud retirar_candidatura retirar_mi_candidatura retirar_postulación formatear_unidad formatear_la_unidad @quite quitá suprima suprimí desinstale desinstalá sobrescriba sobrescribe remueva remueve cierre_su_cuenta cierre_la_cuenta transferir_al_basurero transferir_a_la_papelera
        buy comprar compre adquirir encargar ordenar_ahora comprar_ya comprá precomprar preordenar preordena adquiera adquiere ordene_ahora ordena_ahora
        pay pagar paga pague donar abonar pagá pujar puja_ahora hacer_una_puja pedir_dinero solicitar_dinero hacer_un_donativo hacer_una_donación haz_un_donativo haz_una_donación done_ahora !doná
        buy+order compra
        out cerrar_sesión cierra_sesión desconectarse salir_de_icloud cierre_sesión cierre_la_sesión cierre_su_sesión cerrá_sesión
        off reiniciar reinicia apagar apaga reinicie reiniciá apagá
        book reservar
        book+order reserva
        share compartir comparte comparta
        sub suscribir suscribirse suscribirme suscríbete suscríbase alquilar rentar contratar contrata renovar pedir pide pida pedí alquile alquila contrate contratá renueve renueva renová suscribite
        fund recargar recarga añadir agregar ingresar retirar solicitar depositar sacar transferir transfiere apoyar apoya recargue recargá solicite solicita deposite deposita transfiera transferí apoye agregue agregá añada
        empty vaciar vacía vacíe vaciá
        clear limpiar limpia limpie limpiá
        cancel cancelar cancela anular anula abandonar ignorar desistir desiste cancele cancelá anule desista
        conf realizar realiza hacer haz confirmar confirma finalizar finaliza completar completa terminar termina firmar firma autorizar efectuar formalizar concluir ejecutar procesar aprobar emitir presentar presenta realice haga confirme finalice autorice efectúe apruebe confirmá finalizá realizá completá terminá !hacé
        start iniciar inicia comenzar comienza empezar empieza transmitir
        leave salir abandonar abandona expulsar salga abandone
        end cerrar cierra finalizar terminar desactivar desactiva darse_de_baja dar_de_baja darme_de_baja cerrá desactive desactivá finalice
        put mover mueve trasladar traslada poner enviar tirar pasar
        swap reemplazar reemplaza sustituir sustituye reemplace sustituya
        reset restablecer restablece formatear formatea restablezca formatee
        plan programar agendar planificar
        keep guardar guarda conservar
        open deshacer deshaz recuperar envíame enviarme mándame mandarme crea configura define selecciona
        open abrir ver mostrar editar modificar gestionar administrar cambiar seleccionar elegir buscar encontrar comprobar revisar seguir rastrear descargar subir imprimir copiar pegar exportar importar crear configurar actualizar registrarse introducir leer marcar ordenar filtrar responder rechazar vincular comparar renombrar duplicar archivar bloquear denunciar silenciar probar instalar aceptar unirse obtener tramitar iniciar_sesión añadir_a agregar_a dejar_de pedir_ayuda transferir_e_instalar excluir dejar_en
        go ir continuar volver proceder seguir
        allow permitir permite autorizar aprobar otorgar conceder confiar confía no_volver_a_preguntar no_preguntar_más continuar_de_todos_modos ejecutar_de_todos_modos aprobar_el_plan aprobar_plan aceptar_el_plan aceptar_plan
        order pedido reserva orden encargo
        paid pago transferencia bizum donación giro transacción propina recarga puja
        visit cita viaje vuelo plan turno consulta visita
        abo suscripción membresía plan contrato
        account cuenta cuentas perfil
        trash papelera basura basurero bote_de_basura cesto
        group grupo canal servidor equipo comunidad chat conversación
        session sesión sesiones dispositivos
        money dinero saldo fondos efectivo
        edits cambios cambio borrador modificaciones borradores
        mac equipo ordenador computadora sistema dispositivo disco tarjeta_sd tarjeta_de_memoria disco_duro partición memoria_usb pendrive
        abo prueba periodo_de_prueba mes_gratis
        file archivo archivos existente existentes
        data historial datos caché cookies chat conversación mensajes disco contenido contenidos
        factory ajustes configuración método_de_pago métodos_de_pago forma_de_pago formas_de_pago medio_de_pago medios_de_pago
        erasure eliminación borrado cancelación baja desistimiento
        dispatch envío declaración
        call llamada videollamada directo transmisión_en_vivo en_vivo en_directo
        light filtro* búsqueda búsquedas selección formato texto fondo resaltado estilo sombra borde silencio campo reacción ruido búsqueda* negrita negritas cursiva subrayado tachado sangría sangrías animación animaciones transición transiciones efecto efectos salto saltos me_gusta notificación notificaciones indicador indicadores agrupación color inicio_de_sesión bandera estrella marca_de_verificación chincheta subtítulos subtítulo reconocimiento escucha cerrojo cerrojos seguros resultados_de_búsqueda resultados_de_la_búsqueda término_de_búsqueda términos_de_búsqueda criterio_de_búsqueda criterios_de_búsqueda imagen_de_fondo foto_de_fondo segundo_plano
        aside comentarios feedback sugerencias copia opiniones código códigos
        aside atrás fondo frente adelante delante detrás izquierda derecha datos_de_diagnóstico
        feed boletín newsletter podcast canal
        tail opciones modo online en_línea
        not no nunca
        without sin
        and y e
        or o u
        now ahora ya de_inmediato inmediatamente hoy hoy_mismo obligación_de_pago obligación_de_pagar
        later más_tarde más_adelante después luego automáticamente
        again de_nuevo otra_vez nuevamente volver_a
        to a al para por hacia
        with con mediante vía
        free gratis gratuitamente
        talk por_qué cuándo quién dónde cuál cuáles quieres quiere desea deseas puedes puede olvidaste recientemente error que automáticamente antes_de !cómo *ada *ida segura mínima máxima rápida única anterior reciente pendiente significativa inteligente
        fill el la los las lo un una unos unas de del todo todos todas toda este esta estos estas sí me te se en definitivamente permanentemente siempre para_siempre solo igualmente igual permanente de_todos_modos
        scope siempre vez una_vez usar uso usando usa use app aplicación mientras durante mes hora sesión acceso total completo esta_vez sitio notificaciones cámara micrófono fotos contactos ubicación carpeta alarma temporizador recomendación notificación aviso alerta sugerencia usarse usarla usarlo
        noun mensaje mensajes correo respuesta invitación solicitud foto fotos vídeo video imagen archivo cámara micrófono pantalla enlace lista página nombre nota notas contacto contactos comentario tarjeta cartera wallet inicio elementos ítems mi mis tu tus su sus nuestro nuestra nuestros nuestras pendiente pendientes reciente recientes bluetooth wifi wi_fi luz luces modo sonido datos_móviles ubicación entrada entradas dirección_mac ventana formas_de_pago forma_de_pago evento eventos próximo_horario fotografía fotografías vídeos
        pay+paid transferir transfiere transfiera transferí
        trash+to a_la_papelera
        del+open descartar descarta descarte descartá
        pay+shy dona
        reset+open restaurar restaura restaure
        factory+erasure fábrica
        fund+leave sacar saca
        start+open activar activa active
        send+noun entregar comentar
        send reenviar_invitación reenviar_la_invitación reenviar_invitaciones
        open reenviar reenvía
        request solicitud solicitudes candidatura
        near tu tus su sus un una unos unas el la los las
        talk+tail fallido fallida falló exitoso exitosa completado completada realizado realizada rechazado rechazada
        noun+data contraseña contraseñas credenciales
        light+aside favoritos favorito de_la_selección barra_lateral barra_de_menús barra_de_herramientas barra_de_tareas
        later+near antes_de antes_del
        paid+request oferta
        data+aside spam correo_no_deseado
        order+visit reservación reservaciones
        """),
        // Italian
        (.first, """
        send invia inviare reinvia manda mandare spedisci pubblica pubblicare posta_tutto posta_ora twitta chiama chiamare richiama invita invitare consegna_compito consegna_il_compito consegna_attività vai_in_diretta andare_in_diretta spedire pubblichi chiami telefonare
        del elimina eliminare cancella cancellare rimuovi rimuovere togli disinstalla disinstallare scarta scartare sovrascrivi disdici disdire butta rimuovimi elimini rimuova ritira_candidatura ritira_la_candidatura ritira_domanda ritira_la_domanda ritira_richiesta ritira_la_richiesta formatta_unità formatta_l_unità togliere tolga disinstalli sovrascrivere sovrascriva disdica
        buy acquista acquistare compra comprare preordina preordinare
        pay paga pagare donare fai_un_offerta fai_offerta conferma_ricarica conferma_la_ricarica paghi
        out disconnettiti esci_da_tutti esci_da_icloud esci_dallo_store esci_da_app_store disconnettersi disconnettimi disconnetti_account disconnetti_l_account disconnetti_utente
        off riavvia riavviare spegni spegnere logout arresta_il_sistema arresta_sistema arresta_il_computer arresta_il_mac spenga
        book prenota prenotare
        share condividi condividere condivida
        sub abbonati ordina ordinare noleggia sottoscrivi rinnova abbonarsi noleggiare sottoscrivere rinnovare
        fund ricarica aggiungi preleva richiedi deposita versa trasferisci trasferire prelevare sostieni sostenere supporta ricaricare ricarichi aggiungere aggiunga richiedere richieda depositare versare prelevi chiedi
        empty svuota svuotare
        clear pulisci azzera vuota pulire azzerare
        cancel annulla annullare ignora recedere recedi annulli
        conf conferma confermare completa completare effettua effettuare concludi finalizza esegui eseguire autorizza approva fai procedi_con presenta presentare firma firmare effettui concludere concluda finalizzare esegua autorizzare autorizzi approvare approvi
        start inizia iniziare avvia avviare comincia trasmetti
        leave uscire abbandona abbandonare lascia lasciare lasci
        end chiudi chiudere termina disattiva disattivare disconnetti terminare chiuda disattivi
        put sposta spostare metti
        swap sostituisci sostituire rimpiazza sostituisca rimpiazzare
        reset reimposta reimpostare ripristina formatta formattare reimposti ripristinare formatti
        plan programma programmare pianifica
        keep salva salvare conserva registrare mantieni mantenere
        open recupera
        open apri vedi visualizza mostra modifica gestisci cambia seleziona scegli cerca trova controlla verifica segui traccia scarica carica stampa copia incolla esporta importa crea configura aggiorna accedi registrati iscriviti inserisci leggi segna ordina_per filtra inoltra rispondi rifiuta collega confronta rinomina duplica archivia blocca segnala silenzia prova installa accetta partecipa ottieni aggiungi_al aggiungi_alla aggiungi_ai aggiungi_a porta chiedi_aiuto chiedere_aiuto richiama_messaggio richiama_il_messaggio lascia_sul lascia_nel
        go vai continua procedi torna prosegui
        allow consenti consentire autorizza approva permetti fidati considera_attendibile non_chiedere_più non_chiedere_di_nuovo continua_comunque esegui_comunque approva_piano approva_il_piano accetta_piano accetta_il_piano
        order ordine prenotazione
        paid acquisto pagamento bonifico donazione transazione trasferimento mancia puntata
        visit appuntamento corsa viaggio volo piano visita
        abo abbonamento iscrizione contratto piano
        account account conto profilo
        trash cestino
        group gruppo canale server team comunità conversazione chat
        session sessione sessioni dispositivi
        money denaro soldi credito saldo fondi
        edits modifiche bozza bozze
        mac dispositivo sistema disco scheda_sd scheda_di_memoria disco_rigido partizione chiavetta chiavetta_usb
        abo prova periodo_di_prova mese_gratuito
        file file esistente
        data cronologia dati cache cookie chat conversazione messaggi disco contenuto contenuti volume volumi dischi
        factory impostazioni metodo_di_pagamento metodi_di_pagamento modalità_di_pagamento
        erasure eliminazione cancellazione disdetta recesso
        dispatch invio dichiarazione
        call chiamata videochiamata diretta
        light filtro filtri ricerca ricerche selezione formattazione formato testo sfondo stile evidenziazione campo reazione rumore grassetto corsivo sottolineatura sottolineato barrato rientro animazione animazioni transizione transizioni effetto effetti interruzione mi_piace notifica notifiche bordo ombra contrassegno raggruppamento colore bandierina stella segno_di_spunta puntina sottotitoli riconoscimento ascolto risultati_di_ricerca risultati_della_ricerca termine_di_ricerca termini_di_ricerca criterio_di_ricerca criteri_di_ricerca immagine_di_sfondo foto_di_sfondo
        aside feedback commenti copia suggerimenti codice codici
        aside secondo_piano primo_piano indietro sinistra destra dati_di_diagnostica
        feed newsletter podcast canale
        tail opzioni modalità
        not non mai
        without senza
        and ed !e
        or o oppure
        now ora adesso subito immediatamente obbligo_di_pagamento obbligo_di_pagare
        later più_tardi dopo automaticamente in_seguito
        again di_nuovo nuovamente ancora
        to a ad al alla ai agli alle da per verso
        with con tramite mediante
        free gratis gratuitamente
        talk come perché quando quale quali chi dove vuoi desideri puoi hai dimenticata recente automaticamente prima_di che !è
        fill il lo la i gli le l un uno una di del della dei degli delle dell tutto tutti tutte tutta questo questa questi queste quest sì definitivamente me in nel nella dal dalla dallo solo comunque anche obbligo
        scope sempre volta una_volta sola mentre usi uso utilizzo app accesso completo mese sessione questa_volta sito notifiche fotocamera microfono foto contatti posizione cartella durante utilizzi utilizza
        noun messaggio messaggi email mail email risposta invito inviti foto video immagine videocamera microfono schermo link elenco pagina nome nota note contatto contatti commento carta wallet home elementi modulo richiesta mio mia miei mie tuo tua tuoi tue suo sua suoi sue indirizzo_mac finestra fotografia fotografie cartella_pubblica
        pay+paid trasferisci trasferire preleva prelevare trasferisca
        trash+to nel_cestino al_cestino
        empty+reset inizializza inizializzare
        pay+shy dona
        out+leave esci
        factory+erasure fabbrica
        start+open attiva attivare
        request richiesta richieste candidatura domanda
        talk+tail non_riuscito non_riuscita fallito fallita riuscito riuscita completato completata in_corso necessario necessaria
        near il lo la i gli le un uno una
        noun+data credenziali
        light+aside preferiti preferito dalla_selezione barra_laterale barra_dei_menu barra_strumenti barra_degli_strumenti barra_delle_applicazioni
        later+near prima_di prima_della prima_dell prima_del prima_che
        talk+scope quando
        send+noun commenta
        paid+request offerta
        data+aside spam posta_indesiderata
        tail+noun configurazione
        """),
        // Portuguese
        (.first, """
        send enviar envie mandar publicar postar tuitar tweetar telefonar convidar convide submeter fazer_chamada fazer_ligação ligar_para ligar_agora ligar_novamente ligar_via discar entregar_tarefa entregar_a_tarefa entregar_trabalho entregar_atividade entrar_ao_vivo repostar reposte publique_seu publique_sua publique_um publique_uma ligar_de_volta ligar_usando transmitir_declaração transmitir_a_declaração @publique mande submeta ligue_agora transmitir_ao_vivo transmita_ao_vivo
        del apagar apague apaga excluir exclua eliminar elimine remover remova desinstalar deletar sobrescrever retirar_candidatura retirar_a_candidatura retirar_inscrição retirar_solicitação formatar_unidade formatar_a_unidade retirar_minha_candidatura retirar_a_minha_candidatura desinstale desinstala sobrescreva sobrescreve elimina
        buy comprar compre encomendar adquirir pré_encomendar encomende adquira
        pay+noun+shy doar
        pay doar_para @doe doe_já
        pay pagar pague doe_agora dar_lance fazer_lance pedir_dinheiro solicitar_dinheiro fazer_uma_doação fazer_doação fechar_compra
        buy+order compra
        out deslogar sair_do_icloud
        out+leave sair
        off reiniciar reinicie desligar desligue
        book reservar !reserve
        book+order reserva
        share compartilhar partilhar compartilhe partilhe
        sub assinar assine subscrever subscreva alugar contratar renovar pedir peça alugue contrate renove
        fund recarregar adicionar depositar sacar levantar solicitar transferir pedir peça retirar retire adicione apoiar apoie recarregue deposite saque solicite transfira
        empty esvaziar esvazie
        clear limpar limpe
        cancel cancelar cancele anular ignorar abandonar anule desistir desista
        conf confirmar confirme finalizar finalize concluir conclua fazer faça realizar efetuar completar executar autorizar aprovar processar complete realize efetue aprove
        start iniciar inicie começar comece transmitir
        leave abandonar deixar deixe abandone saia
        end encerrar fechar terminar finalizar desativar desactivar feche encerre desative desactive
        put mover colocar jogar enviar
        swap substituir substitua
        reset redefinir repor restabelecer formatar redefina formate
        plan programar agendar
        keep salvar guardar manter gravar salve guarde
        open desfazer recuperar crie defina selecione
        open abrir ver mostrar editar modificar alterar gerenciar gerir mudar selecionar escolher buscar pesquisar procurar localizar encontrar verificar seguir rastrear acompanhar baixar descarregar carregar imprimir copiar colar exportar importar criar configurar atualizar entrar cadastrar inscrever inserir digitar ler marcar ordenar filtrar encaminhar reencaminhar responder recusar vincular comparar renomear duplicar arquivar bloquear denunciar silenciar testar experimentar instalar aceitar participar obter falar fechar_pedido adicionar_ao adicionar_à adicionar_aos iniciar_sessão deixar_de pedir_ajuda transferir_e_instalar transferir_tudo inserir_e_ligar importar_e_ligar deixar_no deixar_na
        go ir continuar voltar prosseguir avançar
        allow permitir autorizar aprovar confiar não_perguntar_novamente não_voltar_a_perguntar não_perguntar_mais continuar_mesmo_assim executar_mesmo_assim aprovar_plano aprovar_o_plano aceitar_plano aceitar_o_plano
        order encomenda reserva
        order+request pedido
        paid pagamento transferência pix doação transação gorjeta recarga lance
        visit consulta viagem corrida voo plano marcação agendamento horário
        abo assinatura subscrição plano contrato adesão avaliação_gratuita avaliação_grátis período_de_avaliação período_experimental teste_gratuito teste_grátis
        account conta contas perfil
        trash lixo lixeira reciclagem
        group grupo canal servidor equipe equipa comunidade conversa
        session sessão sessões dispositivos aparelhos
        money dinheiro saldo
        edits alterações mudanças rascunho alteração modificações rascunhos
        mac computador dispositivo sistema disco cartão_sd cartão_de_memória disco_rígido partição pen_drive pendrive
        abo teste período_de_teste
        file arquivo arquivos ficheiro ficheiros existente
        data histórico dados cache cookies conversa mensagens disco conteúdo conteúdos chat recentes registros registos
        factory definições configurações ajustes método_de_pagamento métodos_de_pagamento forma_de_pagamento formas_de_pagamento meio_de_pagamento meios_de_pagamento
        erasure exclusão eliminação cancelamento remoção desistência livre_resolução apagamento
        dispatch envio declaração
        call chamada ligação videochamada ao_vivo transmissão_ao_vivo
        light filtro* pesquisa pesquisas busca buscas seleção formatação formato fundo plano_de_fundo estilo destaque reação ruído pesquisa* negrito itálico sublinhado tachado riscado recuo animação animações transição transições efeito efeitos quebra curtida curtidas notificação notificações borda sombra texto seleções agrupamento cor bandeira sinalização estrela marca_de_seleção alfinete legenda legendas início_de_sessão reconhecimento escuta resultados_da_pesquisa resultados_de_pesquisa resultados_da_busca termo_de_pesquisa termos_de_pesquisa termo_de_busca termos_de_busca critérios_de_pesquisa imagem_de_fundo foto_de_fundo indentação segundo_plano luz luzes lâmpada
        aside feedback comentários sugestão cópia código códigos me mim
        aside trás fundo frente esquerda direita dados_de_diagnóstico
        feed newsletter podcast canal boletim
        tail opções modo online
        not não nunca
        without sem
        or ou
        now agora já imediatamente obrigação_de_pagamento obrigação_de_pagar
        later mais_tarde depois automaticamente
        again novamente de_novo voltar_a
        to a ao à aos às para por
        with com via
        free grátis gratuitamente
        talk como por_que quando qual quais quem onde deseja quer pode esqueceu recentemente automaticamente antes_de que !é *ada *ida segura mínima máxima rápida única anterior recente pendente significativa inteligente
        fill o a os as um uma de do da dos das todo toda todos todas tudo este esta isto deste desta sim definitivamente permanentemente em no na nos nas mim só apenas sempre para_sempre mesmo_assim estes estas esse essa esses essas isso
        scope sempre vez uma_vez usar uso durante app aplicação aplicativo mês hora sessão acesso total completo desta_vez site notificações !câmera !câmara microfone fotos contatos localização pasta alarme temporizador recomendação notificação aviso alerta utilização utiliza utilizar
        noun mensagem mensagens email resposta convite convites foto fotos vídeo imagem !câmera !câmara microfone tela ecrã lista página nome nota notas contato contatos contacto comentário cartão carteira wallet itens formulário candidatura elementos ficheiro ficheiros arquivo grupo meu minha meus minhas seu sua seus suas teu tua teus tuas pendente pendentes recente recentes entrada entradas contactos endereço_mac janela lixo_eletrônico lixo_eletrónico correio_de_lixo evento eventos para_o_lixo_eletrônico para_o_lixo_eletrónico para_lixo_eletrônico para_o_email_de_lixo para_email_de_lixo para_o_correio_de_lixo email_de_lixo horário_agendado ao_horário publicação publicações postagem postagens fotografia fotografias vídeos
        pay+paid transferir transfira
        and !e
        send+noun ligar entregar comentar
        send reenviar_convite entregar_declaração entregar_a_declaração
        trash+to para_o_lixo para_a_lixeira ao_lixo
        del+open descartar descarte descarta
        reset+open restaurar restaure
        factory+erasure fábrica
        conf+again repetir
        start+open ativar ative
        request solicitação solicitações pedido_de_amizade pedido_de_ajuda pedido_de_contacto pedido_de_contato pedido_de_informação pedido_de_informações pedido_de_suporte pedido_de_adesão pedido_de_acesso candidatura inscrição
        near o a os as um uma uns umas seu sua seus suas teu tua nesta neste nessa nesse
        talk+tail falhou falhado concluído concluída realizado realizada recusado recusada efetuado efetuada
        noun+data senha senhas palavra_passe palavras_passe credenciais
        light+aside favoritos favorito da_seleção barra_lateral barra_de_menus barra_de_menu barra_de_ferramentas barra_de_tarefas
        later+near antes_de antes_da antes_do
        cancel+open desmarcar desmarque
        send @reenviar
        paid+request oferta
        data+aside spam
        tail+noun configuração
        """),
        // Dutch
        (.last, """
        send verzenden verzend versturen verstuur sturen stuur zenden plaatsen posten publiceren publiceer indienen insturen bellen terugbellen uitnodigen nodig_uit tweeten inzenden plaats_reactie plaats_bericht plaats_opmerking nodig…uit inleveren lever…in post_op bel_terug post_nu post_opmerking post_reactie post_privé ga_live live_gaan reposten dien…in dienen…in bel…terug stuur…in
        del verwijderen verwijder wissen wis weggooien verwerpen verwerp deïnstalleren opzeggen schrappen gooi_weg overschrijf deïnstalleer schrap gooi…weg
        buy kopen koop bestellen bestel aanschaffen preorderen pre_orderen
        pay betalen betaal doneren doneer overmaken overboeken overschrijven afbetalen bod_plaatsen plaats_bod nu_bieden bied_nu doe_een_donatie doe_een_gift maak_over maak_geld_over
        out uitloggen log_uit afmelden meld_af log_nu_uit log…uit meld…af
        off herstarten herstart opnieuw_opstarten opnieuw_starten start_opnieuw zet_uit computer_afsluiten systeem_afsluiten pc_afsluiten mac_afsluiten sluit_computer_af start_opnieuw_op uitzetten
        book reserveren reserveer
        share delen deel
        sub abonneren abonneer huren huur verlengen verleng upgraden boeken boek
        fund opwaarderen toevoegen storten opnemen aanvragen voeg…toe vraag vragen stort intrekken trek…in steun steunen waardeer…op vraag…aan geef
        empty legen leegmaken maak_leeg maak…leeg
        cancel annuleren annuleer negeren negeer stoppen herroepen intrekken trek…in afzeggen zeg…af ontbinden ontbind zeg…op herroep
        conf bevestigen bevestig afronden voltooien voltooi uitvoeren plaats autoriseren goedkeuren accorderen neem afsluiten doe doen rond…af keur…goed autoriseer
        start starten start beginnen begin
        leave verlaten verlaat
        end beëindigen sluiten sluit deactiveren deactiveer stopzetten opheffen hef…op beëindig
        put verplaatsen verplaats leggen leg gooien gooi zetten zet
        swap vervangen vervang overschrijven
        reset herstellen resetten terugzetten formatteren formatteer
        plan plannen inplannen
        keep bewaren bewaar opslaan behouden
        open herstel ongedaan ongedaan_maken doe_mee bellen_via schakel…uit configureer
        open openen bekijken tonen weergeven wijzigen bewerken beheren selecteren kiezen zoeken vinden controleren volgen downloaden uploaden afdrukken kopiëren plakken exporteren importeren maken instellen configureren bijwerken inloggen aanmelden registreren invoeren lezen markeren sorteren filteren doorsturen beantwoorden weigeren koppelen vergelijken activeren dupliceren archiveren blokkeren rapporteren dempen proberen installeren accepteren deelnemen winkelen uitschakelen inschakelen reageren stuur…door installeer schakel activeer bewerk haal…op
        go ga verder terug bekijk toon open wijzig bewerk beheer kies zoek volg stoppen_met stop_met doorgaan ga_door
        allow toestaan sta_toe autoriseer sta…toe vertrouw vertrouwen goedkeuren keur…goed vraag_niet_opnieuw niet_opnieuw_vragen niet_meer_vragen ga_toch_door toch_doorgaan toch_uitvoeren voer_toch_uit plan_goedkeuren plan_accepteren
        order bestelling boeking reservering
        paid betaling aankoop overschrijving overboeking donatie transactie betaalverzoek fooi opwaardering bod
        visit afspraak rit reis vlucht plan reizen
        abo abonnement lidmaatschap contract overeenkomst
        account account accounts profiel
        trash prullenmand prullenbak
        group groep kanaal server team community gesprek
        session sessie sessies apparaten
        money geld saldo tegoed beltegoed
        edits wijzigingen concept
        mac apparaat systeem schijf sd_kaart geheugenkaart harde_schijf partitie usb_stick
        abo proefperiode proefabonnement proefmaand
        file bestand bestanden bestaande
        data geschiedenis *geschiedenis gegevens *gegevens cache cookies chat berichten schijf
        factory instellingen
        erasure verwijdering opzegging annulering herroeping
        dispatch verzending
        call oproep videogesprek uitzending gesprek *gesprek
        light filter* *filter *filters zoekopdracht zoekterm selectie opmaak achtergrond tekst stijl markering favorieten veld *markering zoek* ruis vet cursief onderstreping onderstrepen doorhaling inspringing animatie animaties overgang overgangen effect effecten sortering vind_ik_leuk melding meldingen rand schaduw kleur groepering vlag ster vinkje speld ondertiteling ondertitels markeringen navigatiekolom hartje hartjes favoriet vinkjes
        aside feedback kopie code codes midden me mij mezelf
        aside achtergrond achteren voren voorgrond onderaan bovenaan vooraan achteraan links rechts diagnostische_gegevens onder boven naast
        feed nieuwsbrief podcast kanaal
        tail opties in_de_buurt
        not niet geen nooit
        without zonder
        and en
        or of
        now nu direct meteen met_betalingsverplichting met_betaalverplichting
        later later automatisch na voordat voor_het_verwijderen voor_het_verzenden voor_het_wissen voor_het_betalen voor_verwijderen voor_verzenden
        again opnieuw nogmaals weer
        to naar te !vóór bij voor_alle_apparaten voor_dit_apparaat
        with met via als
        free gratis
        talk hoe waarom wat wanneer wie waar welke wilt kun kunt moet is zijn vergeten onlangs mislukt automatisch fout tijdens geslaagd kunnen kan heeft bezig hebt hebben
        near aan voor van uit in op over
        fill de het een alle alles allen dit deze die je jouw uw ja definitief permanent iedereen mij alleen toch ik ik_wil onmiddellijk ook toe altijd meer
        scope altijd eenmalig één keer één_keer toegang volledige gebruik app maand uur sessie website deze_keer meldingen camera microfoon contacten locatie map zolang tijdens_gebruik tijdens_het_gebruik deze_sessie
        noun bericht antwoord email mail uitnodiging foto video afbeelding camera microfoon scherm link lijst pagina naam notitie notities contact contacten opmerking kaart wallet onderdelen aanvraag formulier bewaarde_plaatsen bezochte_plaatsen recente_plaatsen favoriete_plaatsen belangrijke_plaatsen historische_plaatsen opgeslagen_plaatsen populaire_plaatsen mijn_plaatsen alle_plaatsen nieuwe_post ongelezen_post mac_adres venster nuttige_plaatsen selecteer_plaatsen kies_plaatsen telefoonnummer nummer hulpdiensten alarmnummer aanbieder winkel klantenservice bestel_id fotografie onlangs_verwijderde
        trash+to naar_prullenmand naar_prullenbak naar_de_prullenmand naar_de_prullenbak
        send+shy bel
        send @bel
        factory+erasure fabrieksinstellingen
        account+paid rekening
        fill+noun mijn
        end+shy stop
        paid+request factuur facturen
        clear leeg
        noun+data wachtwoord wachtwoorden
        light+aside menubalk knoppenbalk zijbalk navigatiekolom werkbalk taakbalk
        allow+scope bij_gebruik_van_app bij_gebruik_van_de_app
        request aanvraag sollicitatie
        data+aside spam spammap ongewenste_reclame ongewenste_email ongewenste_mail
        tail+noun configuratie installatie
        """),
        // Swedish
        (.north, """
        send skicka publicera lägg_upp twittra ring_upp bjud_in skicka_in !sänd lämna_in gör_inlägg posta_nu posta_inlägg posta_inlägget posta_kommentar gå_live bjuda_in reposta @posta lägga_upp ringa_upp !sända
        send+shy ring
        send @ring
        del radera ta_bort kasta avinstallera säg_upp förkasta skriv_över avbeställ avboka !släng sudda kassera tabort rensa_senaste ta…bort ångra_köp ångra_köpet slänga säga_upp skriva_över
        buy beställ förbeställ köpa beställa förbeställa
        pay betala donera skänk swisha ge_en_gåva lägg_bud ge_ett_bidrag delbetala
        out logga_ut logga…ut logga_av
        off starta_om stäng_av återstarta stänga_av
        book boka reservera
        share dela
        sub prenumerera abonnera hyr förnya uppgradera
        fund fyll_på ladda lägg_till begär ta_ut sätt_in överför ge dra_tillbaka återkalla stötta stöd
        clear rensa
        cancel avbryt ignorera frånträd dra_tillbaka återkalla avboka
        conf slutför genomför bekräfta lägg godkänn signera fullfölj gör teckna slutföra genomföra godkänna
        start starta börja påbörja
        leave lämna
        end stäng avsluta inaktivera stänga
        put lägg flytta
        swap ersätta !ersätt
        reset återställ nollställ formatera återställa nollställa
        plan schemalägg
        keep spara behåll
        open ångra slå_på
        open öppna visa se redigera ändra hantera välj sök hitta kontrollera följ hämta ladda_ner ladda_upp skriv_ut kopiera klistra_in exportera importera skapa ställ_in konfigurera uppdatera logga_in registrera ange läs markera sortera filtrera vidarebefordra skicka_vidare svara neka länka jämför byt duplicera arkivera blockera rapportera prova installera acceptera gå_med handla gör_om boka_tid beställ_tid lämna_på
        go gå fortsätt tillbaka
        allow tillåt godkänn lita_på lita_alltid_på fråga_inte_igen fortsätt_ändå kör_ändå godkänn_plan godkänn_planen
        order beställning beställningen order ordern bokning bokningen reservation
        paid !köpet betalning betalningen överföring överföringen dricks bud budet
        abo abonnemang abonnemanget prenumeration prenumerationen medlemskap medlemskapet avtal avtalet
        account konto kontot konton profil
        trash papperskorgen papperskorg
        group gruppen grupp kanalen servern teamet chatten konversationen kanal konversation
        session session sessionen enheter
        money pengar saldo
        edits ändringar utkast utkastet ändringarna
        mac datorn dator enhet enheten systemet disken sd_kort minneskort minneskortet hårddisk hårddisken disk partition partitionen usb_minne sd_kortet
        abo provperiod provperioden testperiod provmånad
        file fil filen filer befintlig
        data historik historiken webbhistorik data cache cookies chatt chatten disken konversation *data cacheminne cacheminnet cachen innehåll innehållet webbinformation webbplatsinformation *historik *historiken loggar loggarna
        factory fabriksinställningar inställningar
        erasure radering raderingen uppsägning borttagning frånträdande frånträdandet ånger
        call samtal videosamtal livesändning sändning
        light filter filtret sökning sökningen markering formatering bakgrund bakgrunden text texten stil favoriter sökfält blockering blockeringen sök* favoritmarkering brus fetstil fet_stil kursiv understrykning genomstrykning indrag animering animeringar övergång effekt effekter sidbrytning sidbrytningen sortering gillamarkering avisering aviseringar notis notiser skugga ram färg gruppering flagga flaggan stjärna stjärnan bock bockmarkering nål nålen undertexter kursivering favorit menyraden markeringen
        aside feedback kopia synpunkter kod koden mig
        aside bakåt bakgrunden framåt längst_bak längst_fram vänster höger diagnostikdata diagnostisk_data
        feed nyhetsbrev podcast kanal
        tail alternativ
        not inte ej aldrig
        without utan
        and och
        or eller
        now nu direkt genast
        later senare automatiskt
        again igen på_nytt
        to till att för
        with med via
        free gratis kostnadsfritt
        talk hur varför vad när vem var vilken kan har är blev glömt nyligen automatiskt vill
        fill alla allt den det de en ett denna detta dessa ja permanent mig från av i på ändå endast bara alltid för_alltid ny nytt nya annan annat andra
        scope alltid gång en_gång när_appen_används medan_appen_används appen används åtkomst fullständig månad timme sessionen denna_gång webbplatsen aviseringar kamera mikrofon bilder kontakter plats mapp den_här_gången gången notiser för_den_här_sessionen för_denna_session under_den_här_sessionen
        noun meddelande e_post mejl svar inbjudan bild bilder video kamera mikrofon skärm länk lista sida namn anteckning anteckningar kontakt kontakter kommentar kort plånbok wallet objekt ansökan inlägg min mitt mina din ditt dina mac_adress fönster fönstret sökväg sökvägen epost epostmeddelande meddelandet meddelanden mejlet bilden bilderna videon videor kommentaren kommentarer anteckningen kontakten sidan kortet inlägget svaret objektet köp_i_app köp_i_appar köp_i_appen köp_inom_app köp_inom_appen köp_av köp_inuti_app köp_inuti_appar köp_inuti_appen skärmfri_tid schemalagd_tid ny nytt nya annan annat andra fotografi fotografier
        pay+paid överför
        empty !töm
        trash+to till_papperskorgen
        visit plan tid tiden bokad_tid besök besöket
        dispatch utskick utskicket deklaration deklarationen
        start+open aktivera
        buy+feed !köp
        talk+tail misslyckades lyckades slutfört slutförd slutfördes genomfört genomförd väntar nekades nekad ersatt
        noun+data lösenord lösenordet lösenkod lösenkoden
        light+aside sidofält sidofältet verktygsfältet menyraden verktygsfält aktivitetsfältet
        later+near innan före
        request ansökan
        send+noun kommentera
        paid+request erbjudande erbjudandet
        data+aside skräppost skräpposten spam
        tail+noun konfiguration konfigurationen
        """),
        // Danish
        (.north, """
        send publicer publicér udgiv offentliggør indsend ring_op ring_til inviter aflever gå_live invitér post_en_kommentar post_kommentar slå_kommentar_op sende afsend afsende publicere udgive offentliggøre indsende ringe_op invitere aflevere
        send+shy ring
        send @ring
        send+shy send tweet
        del slet fjern afinstaller overskriv opsig smid_ud forkast afbestil !kassér slette fjerne kasser_kladde kasser_kladden kasser_ændringer kasser_ændringerne kasser_udkast kasser_kommentar kasser_kommentaren kasser_besked kasser_beskeden ryd_seneste fortryd_køb fortryd_købet fortryd_aftale fortryd_aftalen kassere overskrive opsige smide_ud smid…ud forkaste afbestille afinstallere
        buy bestil forudbestil købe bestille forudbestille
        pay betal doner donér giv_et_bidrag støt_nu giv_en_gave afgiv_bud byd_nu giv_en_donation tank_op betale donere
        out log_ud log_af log…ud logge_ud logge_af
        off genstart luk_ned sluk luk_computer_ned luk_computeren_ned start_igen luk_computeren luk_computer genstarte lukke_ned slukke
        book reserver book_nu
        share del
        sub abonner lej forny opgrader
        fund fyld_op tank_op tilføj anmod hæv indsæt overfør giv tilbagekald træk…tilbage støt støtte
        clear ryd rydde
        cancel annuller annullér afbryd ignorer aflys tilbagekald træk…tilbage afmeld annullere afbryde aflyse
        conf gennemfør bekræft godkend afgiv fuldfør afslut læg placer udfør tegn underskriv signer signér foretag gennemføre bekræfte godkende fuldføre
        start start begynd
        leave forlad
        end luk afslut deaktiver lukke afslutte deaktivere
        put flyt læg
        swap erstat erstatte
        reset nulstil gendan formater formatér nulstille gendanne formatere
        plan planlæg
        keep gem arkiver bevar behold gemme arkivere
        open fortryd slå_til slå…fra slå_fra
        open åbn vis se rediger skift administrer vælg søg find kontroller følg hent upload udskriv kopier eksporter importer opret indstil konfigurer opdater log_ind registrer angiv læs marker sorter filtrer videresend send_videre svar afvis tilknyt sammenlign omdøb dupliker bloker rapporter prøv installer accepter deltag bestil_tid book_tid spar bestil_bord bestil_hotel bestil_fly
        go gå fortsæt tilbage
        allow tillad godkend stol_på stol_altid_på spørg_ikke_igen fortsæt_alligevel kør_alligevel godkend_plan godkend_planen
        order ordre ordren bestilling bestillingen booking bookingen reservation
        paid købet betaling betalingen overførsel overførslen drikkepenge bud buddet
        abo abonnement abonnementet medlemskab medlemskabet aftalen
        account konto kontoen profil
        trash papirkurv papirkurven
        group gruppe gruppen kanalen server team samtale samtalen serveren teamet kanal chatten
        session session sessionen enheder
        money penge saldo
        edits ændringer kladde kladden udkast ændring ændringerne ændringen
        mac computer computeren enhed systemet disken sd_kort hukommelseskort hukommelseskortet harddisk harddisken disk drevet partition partitionen usb_nøgle usb_stik sd_kortet
        abo prøveperiode prøvemåned
        file fil filen filer eksisterende
        data historik historikken historie data cache cookies chat disken samtale *data indhold indholdet buffer bufferen *historik chatten samtalen
        factory fabriksindstillinger indstillinger
        erasure sletning opsigelse fortrydelse
        call opkald videoopkald livestream livestreamen liveudsendelse liveudsendelsen
        light filtre filter filteret søgning søgninger markering formatering baggrund baggrunden tekst stil favoritter blokering blokeringen søg* støj fed fed_skrift kursiv understregning gennemstregning indrykning animation animationer overgang effekt effekter sideskift sortering synes_godt_om notifikation notifikationer skygge ramme farve gruppering menu flag flaget stjerne hak flueben undertekster favorit sidebjælken indholdsoversigten indholdsoversigt markeringen sammenkædning sammenkædningen
        aside feedback kopi kode koden mig
        aside bagud baggrunden bagest forrest venstre højre bagerst diagnosticeringsdata diagnosedata
        feed nyhedsbrev podcast kanal
        tail muligheder
        not ikke aldrig
        without uden
        and og
        or eller
        now nu straks med_det_samme
        later senere automatisk
        again igen på_ny
        to til at listen_over for
        with med via
        free gratis
        talk hvordan hvorfor hvad hvornår hvem hvor hvilken kan har er glemt nylig automatisk vil kunne
        fill alle alt den det de en et denne dette disse ja permanent mig fra af i på alligevel kun altid for_altid ny nyt nye anden andet andre
        scope altid gang én_gang brug appen fuld adgang måned time sessionen denne_gang notifikationer kamera mikrofon fotos kontakter lokalitet mappe ved under når_appen_bruges mens_appen_bruges når_appen_er_i_brug for_denne_session i_denne_session
        noun besked mail email svar invitation foto fotos billede video kamera mikrofon skærm link liste side navn note noter kontakt kontakter kommentar kort wallet emner ansøgning opslag min mit mine din dit dine mac_adresse vindue vinduet meddelelser beskeden beskeder mailen mails billeder billedet billederne videoen videoer kommentaren kommentarer noten noterne kontakten siden kortet opslaget invitationen e_mailen køb_i_app køb_i_apps køb_i_appen køb_i_appene køb_af skærmfri_tid ny nyt nye anden andet andre fotografi fotografier
        pay+paid overfør
        trash+to til_papirkurv til_papirkurven
        send+noun slå_op kommenter
        visit plan aftale aftalen rejse rejsen tid tiden
        empty !tøm tømme
        dispatch afsendelse
        start+open aktiver
        buy+feed køb
        talk+tail mislykkedes lykkedes gennemført fuldført venter afvist kræves udløbet
        noun+data adgangskode adgangskoden adgangskoder kodeord
        light+aside menulinjen værktøjslinjen sidepanelet indholdsoversigten proceslinjen
        later+near før inden
        request ansøgning ansøgningen
        paid+request tilbud tilbuddet
        data+aside spam spammappe spammappen uønsket_post uønsket_mail
        tail+noun konfiguration konfigurationen opsætning opsætningen
        """),
        // Norwegian
        (.north, """
        send publiser legg_ut ring_opp inviter send_inn lever_inn lever_oppgaven lever_oppgave gå_live sende utgi publisere legge_ut ringe_opp invitere sende_inn levere_inn
        send+shy ring
        send @ring
        send+shy send tweet
        del slett fjern forkast avinstaller overskriv si_opp avbestill slette fjerne @kast angre_kjøp angre_kjøpet angre_avtalen forkaste avinstallere overskrive avbestille
        buy bestill forhåndsbestill kjøpe bestille forhåndsbestille
        pay betal doner gi_en_gave gi_et_bidrag legg_inn_bud gi_bud gi_en_donasjon betale donere
        out logg_ut logg_av logg…ut logg…av logge_ut logge_av
        off start_på_nytt slå_av omstart start_datamaskinen_på_nytt start_maskinen_på_nytt start_mac_på_nytt start_maskin_på_nytt starte_på_nytt
        book reserver book_nå book_nu
        share del
        sub abonner lei forny oppgrader
        fund fyll_på legg_til be_om ta_ut sett_inn overfør sende gi trekk trekk…tilbake støtt støtte
        clear rydd rydde
        cancel avbryt kanseller ignorer annuller avlys avlyse trekk trekk…tilbake avbestill avbryte kansellere annullere
        conf fullfør bekreft gjennomfør godkjenn legg_inn legg utfør plasser tegn signer underskriv lever fullføre bekrefte gjennomføre godkjenne
        start start begynn
        leave forlat
        end lukk avslutt deaktiver lukke avslutte deaktivere
        put flytt legg
        swap erstatt erstatte
        reset nullstill tilbakestill gjenopprett formater nullstille tilbakestille gjenopprette formatere
        plan planlegg
        keep lagre arkiver behold arkivere
        open angre slå_på slå…av
        open åpne vis se rediger endre administrer velg søk finn kontroller følg last_ned last_opp skriv_ut kopier lim_inn eksporter importer opprett konfigurer oppdater logg_på logg_inn registrer angi les marker sorter filtrer videresend send_videre svar avslå koble sammenlign dupliser blokker rapporter prøv installer godta bli_med bestill_time bestill_timeavtale spar bestill_hotell bestill_bord bestill_flyreise bestill_fly
        go gå fortsett tilbake
        allow tillat godkjenn stol_på stol_alltid_på ikke_spør_igjen fortsett_likevel kjør_likevel godkjenn_plan godkjenn_planen
        order bestilling bestillingen ordre ordren reservasjon
        paid kjøpet betaling betalingen overføring overføringen bud budet
        abo abonnement abonnementet medlemskap medlemskapet
        account konto kontoen profil
        trash papirkurv papirkurven
        group gruppe gruppen kanalen server team samtale samtalen serveren teamet kanal chatten
        session økt økten enheter
        money penger saldo
        edits endringer utkast utkastet kladd endringene kladden
        mac datamaskin datamaskinen maskinen enhet systemet disken sd_kort minnekort minnekortet harddisk harddisken disk partisjon partisjonen minnepinne minnepinnen sd_kortet
        abo prøveperiode prøvemåned
        file fil filen filer eksisterende
        data logg loggen historikk historikken data buffer cache cookies informasjonskapsler chat disken samtale *data hurtigbuffer hurtigbufferen innhold innholdet *loggen logger loggene chatten samtalen
        factory fabrikkinnstillinger innstillinger
        erasure sletting oppsigelse fjerning angring
        call anrop videoanrop videosamtale direktesending direktesendingen direktesend livestream
        light filter filtre filtrene søk søket formatering bakgrunn bakgrunnen tekst markering stil favoritter blokkering blokkeringen søk* støy fet fet_skrift kursiv understreking gjennomstreking innrykk animasjon animasjoner overgang effekt effekter sideskift sortering varsel varsler varslinger skygge ramme farge gruppering flagg flagget stjerne hake haken undertekster teksting favoritt mellomrom avsnittsmellomrom merkingen markeringen
        aside tilbakemelding kopi kode koden meg
        aside bakover bakerst fremst venstre høyre diagnosedata
        feed nyhetsbrev podkast kanal
        tail valg
        not ikke aldri
        without uten
        and og
        or eller
        now nå straks umiddelbart
        later senere automatisk
        again igjen på_nytt
        to til !å for
        with med via
        free gratis
        talk hvordan hvorfor hva når hvem hvor hvilken kan har er glemt nylig automatisk vil kunne
        fill alle alt den det de en et denne dette disse ja permanent meg fra av i på likevel bare alltid for_alltid ny nytt nye annen annet andre
        scope alltid gang én_gang bruk appen full tilgang måned time økten denne_gangen varslinger kamera mikrofon bilder kontakter posisjon mappe ved under når_appen_er_i_bruk mens_appen_er_i_bruk når_appen_brukes varsler for_denne_økten i_denne_økten for_denne_økta
        noun melding e_post svar invitasjon bilde bilder video kamera mikrofon skjerm lenke liste side navn notat notater kontakt kontakter kommentar kort wallet lommebok objekter søknad innlegg min mitt mine din ditt dine mac_adresse vindu vinduet epost meldingen meldinger e_posten bildet bildene videoen videoer kommentaren kommentarer notatet notatene kontakten siden kortet innlegget invitasjonen kjøp_i_app kjøp_i_apper kjøp_i_appen kjøp_inne_i_appen kjøp_av skjermfri_tid planlagt_tid ny nytt nye annen annet andre fotografi fotografier
        pay+paid overfør
        trash+to til_papirkurven til_papirkurv
        visit plan time timen reise reisen avtale avtalen
        empty !tøm tømme
        dispatch sending utsending skattemelding skattemeldingen
        start+open aktiver
        buy+feed kjøp
        talk+tail mislyktes fullført gjennomført vellykket venter avvist kreves utløpt
        noun+data passord passordet passordene
        light+aside sidepanelet sidefeltet menylinjen verktøylinjen sidelinjen oppgavelinjen
        later+near før
        request søknad søknaden
        send+noun kommenter
        paid+request tilbud tilbudet
        data+aside søppelpost søppelposten spam
        tail+noun konfigurasjon konfigurasjonen oppsett oppsettet
        """),
        // Finnish
        (.first, """
        send lähetä julkaise soita twiittaa postaa kutsu palauta_tehtävä palauta_tehtävät postita
        del poista hävitä irtisano poista_asennus pyyhi hylkää_viesti peru_hakemus peruuta_hakemus peru_hakemukseni peru_hakemuksesi
        buy osta ennakkotilaa
        pay maksa lahjoita tee_tarjous huuda_nyt tee_lahjoitus lataa_saldoa
        out kirjaudu_ulos kirjaa_ulos kirjaa…ulos
        off käynnistä_uudelleen sammuta käynnistä…uudelleen
        book varaa
        share jaa
        sub tilaa vuokraa uusi uudista uudistaa
        fund lisää siirrä pyydä nosta täydennä talleta
        empty tyhjennä
        cancel peruuta peru hylkää
        conf vahvista viimeistele tee suorita hyväksy
        start aloita käynnistä
        leave poistu eroa
        end sulje lopeta päätä poista_käytöstä poista…käytöstä
        put siirrä heitä
        swap korvaa
        reset nollaa alusta
        plan ajoita
        keep tallenna säilytä pidä
        open kumoa laita_päälle laita…pois ota…käyttöön soita_ääni soita_ääntä soita_musiikkia soita_kappale soita_video
        open avaa näytä katso muokkaa hallitse muuta vaihda valitse hae etsi tarkista seuraa lataa tulosta kopioi liitä vie tuo luo määritä päivitä kirjaudu rekisteröidy syötä lue merkitse järjestä suodata välitä lähetä_edelleen vastaa yhdistä vertaa ota_käyttöön nimeä arkistoi estä ilmoita mykistä kokeile asenna liity lisää_ostoskoriin poista_suodattimet hyväksy_kutsu hylkää_kutsu avaa_kutsu kutsu_hyväksyttiin kutsu_hyväksytty kutsu_kumottu kutsu_lähetetty kutsu_ei kutsu_peruttu kutsu_vanhentunut kutsu_odottaa kutsu_hylättiin kutsu_lukittu lähetä…edelleen lähetä…eteenpäin lähetä_eteenpäin
        go siirry jatka takaisin mene
        allow salli hyväksy luota älä_kysy_enää älä_kysy_uudelleen jatka_silti suorita_silti hyväksy_suunnitelma
        order tilaus tilauksen varaus varauksen
        paid maksu maksun osto oston ostos siirto siirron tilisiirto tilisiirron
        abo jäsenyys jäsenyyden sopimus sopimuksen tilaus
        account tili tilin tililtä tileiltä käyttäjätili tilini tiliäni tilisi
        trash roskakori roskakoriin roskakorin
        group ryhmästä ryhmä ryhmän kanavalta palvelimelta tiimistä keskustelusta
        session istunto istunnot laitteista laitteilta
        money rahaa saldoa
        edits muutokset luonnos luonnoksen muutoksia luonnokset
        mac tietokone laite järjestelmä levy levyn sd_kortti muistikortti muistikortin kiintolevy kiintolevyn usb_tikku usb_tikun
        abo kokeilujakso kokeilu
        file tiedosto tiedostot
        data historia keskustelu tiedot välimuisti evästeet levy *historia *tiedot taltio taltiot taltion levyn levyt sisältö sisällön lokit loki äskeiset
        factory asetukset
        call puhelu puhelun videopuhelu suora_lähetys suoran_lähetyksen livelähetys livelähetyksen
        light suodat* haku valinta muotoilu tausta teksti korostus esto eston lukitus lukituksen mykistys mykistyksen valinnat tallennus tallennukset haku* tausta* kohina kohinaa lihavointi lihavoinnin kursivointi kursivoinnin alleviivaus alleviivauksen yliviivaus yliviivauksen sisennys sisennyksen animaatio siirtymä tehoste tehosteet sivunvaihto lajittelu lajittelun tykkäys tykkäyksen ilmoitus ilmoitukset ilmoituksen varjo reunus väri ryhmittely ryhmittelyn tähti tähden valintamerkki tekstitys tekstitykset kiinnitys kiinnityksen sisäänkirjautuminen sisäänkirjautumisen kirjautuminen kirjautumisen lippu lipun sivupalkista sivupalkki työkalupalkista vaimennus vaimennuksen
        aside palautetta palaute kopio koodi koodin minulle itselleni
        aside taakse taustalle eteen vasemmalle oikealle diagnostiikkatiedot
        feed uutiskirje podcast kanava
        not älä ei
        without+keep tallentamatta
        and ja sekä
        or tai
        now nyt heti
        later myöhemmin automaattisesti
        again uudelleen uudestaan
        free ilmaiseksi maksutta
        talk miten miksi mikä milloin kuka missä haluatko voit on äskettäin automaattisesti epäonnistui
        fill kaikki kaikilta minulta pysyvästi kyllä lopullisesti silti vain tämä tämän nämä oma haluan ulos
        scope aina kerran käytettäessä appia sovellusta käytön_aikana täysi pääsy kuukaudeksi istunnon tällä_kertaa sivusto ilmoitukset kamera mikrofoni kuvat sijainti
        noun viesti viestin vastaus kuva kuvat kuvaa video kamera mikrofoni näyttö linkki luettelo sivu muistiinpano yhteystieto kommentti kortti lompakko kutsun hakemus kohteet mac_osoite ikkuna ikkunan
        trash+to roskakoriin roskiin
        visit suunnitelma ohjelma aika ajan lento lennon matka matkan käynti käynnin ajanvaraus ajanvarauksen kyyti kyydin
        dispatch lähetys lähetyksen
        talk+tail epäonnistui onnistui vanhentunut peruttu hylätty hyväksytty päivitetty vahvistettu
        reset+open palauta
        factory+erasure tehdasasetukset
        noun+data salasana salasanan salasanat salasanaa salasanoja pääsykoodi pääsykoodin pääsykoodia
        light+aside suosikeista valikkoriviltä dockista työkaluriviltä työkalupalkista sivupalkista tehtäväpalkista
        later+near ennen
        erasure peruutus peruutuksen peruuttaminen poisto poiston
        request hakemus hakemuksen hakemukseni hakemuksesi
        send+noun kommentoi
        paid+request tarjous tarjouksen
        data+aside roskaposti roskapostit roskapostin roskapostiin roskapostikansio roskapostikansion
        tail on
        """),
        // Polish
        (.first, """
        send wyślij prześlij opublikuj publikuj zadzwoń oddzwoń zaproś tweetuj opublikuj_opinię oddaj_zadanie oddaj_pracę wysłać nadaj_przesyłkę nadaj_paczkę nadaj_na_żywo podaj_dalej opublikować zadzwonić zaprosić przesłać tweetnij
        del usuń usuwaj skasuj wymaż odinstaluj porzuć nadpisz wyrzuć wypowiedz usunąć odinstalować odrzuć_wiadomość skasować wykasuj wykasować wyrzucić nadpisać wymazać
        buy kup kupuję kupić zamów zamawiam zamówić
        pay zapłać płacę zapłacić opłać przelej wpłać doładuj spłać wypłać przekaż_darowiznę daj_datek wesprzyj wspieraj licytuj złóż_ofertę płać opłacić przelać wpłacić doładować spłacić wypłacić
        out wyloguj wyloguj_się wylogować wylogować_się
        off uruchom_ponownie wyłącz zrestartuj zamknij_system ponownie_uruchom restartuj uruchomić_ponownie wyłączyć zrestartować
        book zarezerwuj rezerwuj rezerwuję
        share udostępnij
        sub subskrybuj zasubskrybuj wypożycz odnów wynajmij przedłuż odnowić wynająć przedłużyć
        fund dodaj przekaż zasil poproś wycofaj dodać przekazać zasilić wycofać
        empty opróżnij opróżnić
        clear wyczyść wyczyścić
        cancel anuluj zrezygnuj odrzuć odwołaj odstąp wycofaj anulować zrezygnować odrzucić odwołać
        conf złóż potwierdź potwierdzam dokończ sfinalizuj zrealizuj wykonaj zatwierdź autoryzuj zakończ zrób dokonaj złożyć potwierdzić dokończyć zrealizować wykonać zatwierdzić
        start rozpocznij uruchom zacznij
        leave opuść wyjdź opuścić wyjść
        end zamknij zakończ dezaktywuj zamknąć zakończyć dezaktywować
        put przenieś wrzuć
        swap zastąp zamień zastąpić zamienić
        reset zresetuj przywróć wyzeruj resetuj sformatuj formatuj zresetować przywrócić sformatować
        plan zaplanuj
        keep zapisz zapisuj zachowaj zachowuj pozostaw pozostawiaj zachowywania zapisywania zapisania
        open cofnij instaluj
        open otwórz zobacz pokaż edytuj zarządzaj zmień wybierz szukaj znajdź sprawdź śledź pobierz drukuj kopiuj wklej eksportuj importuj utwórz skonfiguruj zaktualizuj zaloguj zarejestruj wpisz czytaj oznacz sortuj filtruj odpowiedz odmów połącz porównaj włącz obserwuj archiwizuj zablokuj zgłoś wycisz wypróbuj zainstaluj zaakceptuj dołącz prześlij_dalej prześlij_plik prześlij_film prześlij_zdjęcie dodaj_do prześlij…dalej
        go przejdź kontynuuj wróć dalej wstecz
        allow pozwól pozwalaj zezwól zezwalaj zatwierdź zaufaj ufaj nie_pytaj_ponownie nie_pytaj_więcej kontynuuj_mimo_to kontynuuj_mimo_wszystko uruchom_mimo_to zatwierdź_plan zaakceptuj_plan
        order zamówienie zamówienia rezerwację rezerwacja rezerwacji
        paid zakup płatność przelew transakcję wpłatę darowiznę napiwek spłatę spłaty wpłaty płatności płatnością zakupu zakupów przelewu przelewów datku transakcji
        visit wizytę przejazd podróż lot plan termin
        abo subskrypcję subskrypcja abonament członkostwo umowę
        account konto konta profil
        trash kosz kosza
        group grupę grupy kanał serwer zespół czat rozmowę
        session sesję sesje urządzeń
        money pieniądze środki saldo datek
        edits zmiany zmian wersję_roboczą wersje_robocze szkic wpis
        mac komputer urządzenie system dysk kartę_sd kartę_pamięci dysk_twardy partycję pendrive nośnik
        abo okres_próbny bezpłatny_okres subskrypcji abonamentu członkostwa umowy
        file plik pliki istniejący
        data historię dane czat pamięć cookies rozmowę dysk zawartość zawartości
        factory ustawienia_fabryczne ustawienia fabrycznych
        erasure usunięcie anulowanie rezygnację odstąpienie
        dispatch wysłanie wysyłkę deklarację zeznanie
        call połączenie transmisję rozmowę_wideo wideorozmowę rozmowę_telefoniczną
        light filtr* wyszukiwanie zaznaczenie formatowanie tło tekst flagę flagi oznaczenie wybór wyszukiwania szukania tekstowe tła pole wyróżnienie wyróżnienia wyszuk* szum szumy blokadę blokady pogrubienie kursywę podkreślenie przekreślenie wcięcie animację animacje przejście efekt efekty podział sortowanie polubienie powiadomienie powiadomienia powiadomień cień obramowanie kolor grupowanie format gwiazdkę znacznik napisy przypięcie logowanie automatyczne_logowanie
        aside opinię kopię kod mi mnie
        aside spód tyłu przodu lewo prawo dane_diagnostyczne
        feed newsletter podcast kanał
        not nie nigdy
        without bez
        without+keep bez_zapisywania
        and i oraz
        or lub
        now teraz natychmiast od_razu
        later później automatycznie
        again ponownie jeszcze_raz
        to do dla
        with z przez
        free bezpłatnie za_darmo
        talk jak dlaczego co kiedy kto gdzie czy chcesz możesz ostatnio automatycznie zapomniałeś nie_pamiętasz łatwo możliwe niemożliwe trudno
        fill wszystko wszystkie wszystkich te ten tę to na zawsze u mnie tak trwale mimo_to tylko się w o obowiązkiem zapłaty
        scope zawsze raz dostęp pełny używam aplikacji gdy podczas używania miesiąc tym_razem witryna powiadomienia aparat mikrofon zdjęcia kontakty położenie folder jednorazowo tej_sesji sesji
        noun wiadomość email odpowiedź zaproszenie zdjęcie zdjęcia wideo aparat kamerę mikrofon ekran łącze lista strona nazwa notatka notatki kontakt kontakty komentarz kartę wallet portfel rzeczy wpis formularz zgłoszenie moje mój moją twoje twój twoją adres_mac okno włącz_i_wyłącz listę_urządzeń fotografie fotografii fotografię
        trash+to do_kosza
        start+open aktywuj
        talk+tail nie_powiodło_się zakończone zakończono nieudane udane
        noun+data hasło hasła
        light+aside ulubionych paska_bocznego paska_menu paska_narzędzi docka paska_zadań
        later+near przed
        request wniosek podanie zgłoszenie zgłoszenia
        send+noun skomentuj
        paid+request oferta ofertę
        data+aside spam spamu
        tail+noun konfigurowanie konfigurację konfiguracja konfiguracji
        tail metoda metodę metody sposób sposobu
        """),
        // Turkish
        (.tight, """
        send gönder gönderin yayınla yayınlayın yayımla davet_et davet_edin tweetle yolla 'i_ara görüntülü_ara sesli_ara geri_ara telefon_et ödevi_teslim_et ödev_teslim_et teslim_et epostala epostalayın canlı_yayına_geç sesli_arama_yap görüntülü_arama_yap yeniden_paylaş hemen_ara şimdi_ara
        del sil silin kaldır kaldırın çıkar üzerine_yaz vazgeç_ve_sil sözleşmeden_cay sözleşmeden_dön
        buy satın_al satın_alın hemen_al şimdi_al sipariş_ver sipariş_verin siparişinizi_verin siparişi_ver siparişi_verin
        pay !öde ödeyin bağış_yap bağışla havale_et teklif_ver işlemi_onayla işlemi_onaylayın işlemi_tamamla
        out oturumu_kapat çıkış_yap çıkış_yapın
        off yeniden_başlat yeniden_başlatın sistemi_kapat bilgisayarı_kapat
        book rezerve_et yer_ayırt
        share paylaş paylaşın
        sub abone_ol kirala yenile
        fund yükle ekle gönder iste çek yatır geri_çek destekle destek_ol
        empty boşalt boşaltın
        clear temizle temizleyin
        cancel iptal_et iptal vazgeç vazgeçin geri_çek
        conf onayla onaylayın tamamla tamamlayın yap gerçekleştir bitir bitirin yapın gerçekleştirin doğrula doğrulayın
        start başlat başla
        leave çık ayrıl
        end kapat sonlandır devre_dışı_bırak bitir bitirin devreden_çıkar
        put taşı
        reset sıfırla biçimlendir formatla
        plan zamanla planla
        keep kaydet sakla
        not+keep kaydetme
        open geri_al kurtar
        open aç göster görüntüle düzenle yönet değiştir seç bul kontrol_et takip_et indir yazdır kopyala yapıştır aktar oluştur ayarla yapılandır güncelle giriş_yap kaydol gir oku işaretle sırala filtrele ilet yanıtla reddet bağla karşılaştır etkinleştir arşivle engelle bildir dene kur kabul_et katıl git devam_et sepete_ekle ara ekle öne_çıkar diski_çıkar disk_görüntüsünü_çıkar güvenle_çıkar arşivden_çıkar otel_rezervasyonu_yap masa_rezervasyonu_yap otel_rezervasyonu alışveriş_yap alışveriş_yapın arama_yap yazdırın
        go devam geri
        allow izin_ver izin_verin onayla güven yeniden_sorma tekrar_sorma bir_daha_sorma yine_de_sürdür yine_de_devam_et yine_de_çalıştır planı_onayla
        order sipariş* rezervasyon*
        paid ödeme* alışveriş* transfer* havale* satın_alma satın_almayı satın_alımı
        abo abonelik* aboneliğ* üyelik* üyeliğ*
        account hesap hesab*
        trash çöp çöpü çöpten çöp_sepeti çöp_kutusu çöp_sepetine çöp_kutusuna çöp_sepetini çöp_kutusunu çöpünü !çöpe geri_dönüşüm_kutusu geri_dönüşüm_kutusunu
        group grup* gruptan kanal* sunucu* yazışma* sohbetten sohbetinden
        session oturum* aygıtlar*
        money para bakiye*
        edits değişiklik* taslak taslağ* değişikliğ* taslak*
        mac bilgisayar* sistem* aygıt disk* sd_kartı hafıza_kartı hafıza_kartını bellek_kartı bellek_kartını sabit_disk sabit_diski usb_bellek usb_belleği sürücüyü
        abo deneme*
        file dosya*
        data geçmiş* veri* sohbet* önbellek* çerez* mesajlar* geçmişi önbelleğ* içerik* içeriğ*
        factory ayarlar* ayarları ödeme_yöntemini ödeme_yöntemi ödeme_yöntemleri
        call arama* yayın*
        light filtre* seçim* biçimlendirme* metin metni arka_plan arka_planı arka_plana gürültü gürültüyü engel* işaret* beğeni* eşleme* sabitleme* kilit* kilid* yıldız* bayrağı bağlantısını yetkiyi kalın_yazıyı italik* altı_çizili* üstü_çizili* girinti* animasyon* geçişi efekt* sayfa_sonunu sıralama* bildirim* gölge* kenarlık* renk rengi gruplandırma* stil* biçim* iğne* altyazı* bölünmüş_görünümü oturum_açmayı oturum_açma para_iadesi para_iadesini iade* otomatik_giriş otomatik_girişi
        aside geribildirim kopya* kodu kod bana
        aside arkaya !öne geri_bildirim geri_bildirimi geribildirimi sola sağa geriye
        feed bülten* kanal*
        tail seçenekleri yöntemi yöntemleri ayarları geçmişi
        not silme gönderme verme yok değil
        and ve
        or veya
        now şimdi hemen
        later sonra otomatik_olarak
        again tekrar yeniden
        with ile
        free ücretsiz
        talk nasıl neden ne_zaman kim nerede mi mı mu mü silinenler gönderilenler otomatik
        fill 'i tümünü tüm hepsini bu bunu herkesten benden kalıcı_olarak evet herkese yalnızca sadece yine_de
        scope her_zaman bir_kez bu_sefer uygulamayı kullanırken tam erişime erişimine bildirimlere konuma kameraya mikrofona fotoğraflara oturum_için bir_defa bu_seferlik seferlik tek_seferlik
        noun mesaj mesajı e posta e_posta yanıt fotoğraf* öğe* video* kamera* mikrofon* ekran* bağlantı liste* sayfa* not* kişi* yorum* kart* cüzdan sepet* başvuru* yer_işareti yer_işaretini yer_imi yer_imini yer_işaretleri yer_işaretlerini yer_imleri yer_imlerini işaretli kilitli hesap_tablosu hesap_tablosunu pencere pencereyi para_birimi para_birimini eposta epostayı epostaları keyfini_çıkarın keyfini_çıkar tadını_çıkarın tadını_çıkar
        visit plan* planı randevu* uçuş* seyahat*
        reset+open geri_yükle
        factory+erasure fabrika
        without+keep kaydetmeden kaydedilmeden
        dispatch gönderimi gönderim göndermeyi
        cancel+put at
        noun+data şifre* parola*
        near oturumda
        light+aside favori* kenar_çubuğundan menü_çubuğundan araç_çubuğundan görev_çubuğundan sık_kullanılanlardan sık_kullanılanlar
        erasure cayma* silmeyi kaldırmayı iptali iptalini
        request başvuru* başvuruyu başvurumu başvurunu
        send+noun yorum_yap
        paid+request teklif teklifi
        data+aside spam spamı önemsiz_posta önemsiz_eposta önemsiz_epostaları gereksiz_posta gereksiz_eposta istenmeyen_eposta istenmeyen_postaları
        to için
        tail+noun kurulum kurulumu kurulumunu
        """),
        // Russian
        (.first, """
        send отправить отправьте отправь отправлять опубликовать опубликуйте публиковать позвонить перезвонить пригласить послать пригласите позвоните опубликуй опубликовать_отзыв сдать_задание сдать_работу разместить_объявление подать подайте сделать_репост репостнуть разместить_приватно позвони перезвоните перезвони пригласи выложить выложите выложи отослать отошлите подай пошлите передать_показания передать_файл передать_файлы передать_документы передать_данные передать_сообщение
        del удалить удалите стереть деинсталлировать перезаписать удали сотрите сотри выбросить выбросьте выброси деинсталлируйте перезапишите
        buy купить купите приобрести заказать закажите разместить_заказ разместите_заказ купи закажи приобретите заказываю покупаю
        pay оплатить оплатите заплатить пожертвовать пополнить пополните выплатить выплатите сделать_ставку поставить_ставку сделать_пожертвование оплати заплатите пожертвуйте пополни оплачиваю
        out+leave выйти выйдите выход выйди
        off перезагрузить выключить перезагрузите выключите перезагрузиться завершение_работы завершить_работу завершение_сеанса перезапустить перезапустите перезагрузи выключи перезапусти
        book забронировать бронировать забронируйте забронируй
        share поделиться поделитесь поделись
        sub перевести подписаться арендовать продлить взять_напрокат подпишитесь подпишись арендуйте продлите продли
        fund добавить внести вывести запросить перевести снять отозвать поддержать поддержите добавьте добавь внесите внеси выведите запросите запроси снимите сними переведите переведи отзовите отзови поддержи
        clear очистить очистите очисти
        cancel отменить отказаться отклонить отмените расторгнуть отозвать отмени откажитесь расторгните отзовите отзови
        conf оформить подтвердить подтверждаю завершить выполнить сделать совершить погасить оформите подтвердите завершите погасите подать подайте одобрить одобряю оформи подтверди заверши выполните сделайте совершите провести проведите
        start начать запустить
        leave покинуть исключить покиньте покинь исключите исключи
        end завершить закрыть деактивировать прекратить завершите заверши закройте закрой прекратите деактивируйте
        put переместить перенести
        swap заменить замените замени
        reset сбросить форматировать отформатировать сбросьте сбрось отформатируйте
        plan запланировать
        keep сохранить сохранять оставлять оставить
        open вернуть заказать_столик выключить_и_продолжить настройка
        open открыть посмотреть показать просмотреть изменить править редактировать управлять выбрать найти искать проверить отследить скачать загрузить печатать копировать вставить экспортировать импортировать создать настроить обновить войти зарегистрироваться ввести читать отметить сортировать ответить переслать связать сравнить включить отключить архивировать заблокировать пожаловаться попробовать установить принять присоединиться
        go перейти продолжить назад далее вернуться
        allow разрешить разрешать одобрить доверять больше_не_спрашивать все_равно_продолжить всё_равно_продолжить все_равно_выполнить одобрить_план принять_план утвердить_план
        allow+scope однократно при_использовании_приложения
        order заказ бронирование бронь предзаказ предзаказа
        paid покупку покупка оплату платеж платёж перевод кредит задолженность долг ставка ставку
        visit поездку запись рейс рейса перелет встречу
        abo подписку подписка подписки членство
        account аккаунт аккаунта аккаунтов учетную_запись учётной_записи профиль профиля счет счёт
        trash корзину корзины
        group группы группу канал канала сервер сервера команду чата беседу беседы разговор разговора
        session сеанс сеансы устройств устройствах системы сеанса
        money деньги средства баланс
        edits изменения черновик правки черновики изменений
        mac компьютер систему устройство диск карту_памяти жесткий_диск накопитель флешку флэшку sd_карту
        abo пробный_период пробную договор
        file файл файлы
        data историю данные чат переписку кэш журнал журналы логи недавние содержимое
        factory настройки настроек
        erasure удаление отмену
        dispatch отправку декларацию
        call вызов звонок трансляцию видеозвонок видеовызов прямой_эфир
        light фильтр* поиск выделение форматирование фон текст шум шумы поиска поиски полужирный курсив подчеркивание зачеркивание отступ анимацию переход эффект эффекты разрыв сортировку лайк уведомление уведомления тень рамку цвет группировку формат стиль флажок флаг флаги звездочку звезду галочку галочки булавку булавки субтитры закрепление вход автоматический_вход бокового_меню строки_меню
        aside отзыв копию код слева справа сверху снизу вверху внизу рядом в_центре по_центру в_границах мне себе
        aside назад план плане переднем архив влево вправо диагностические_данные
        feed рассылку новости канал
        not не никогда
        without без
        without+keep без_сохранения
        and и
        or или
        now сейчас немедленно сразу
        later позже потом автоматически
        again повторно еще_раз снова заново
        to к на в для
        with через с
        free бесплатно
        talk как почему что когда кто где хотите можете ли недавно автоматически забыли чтобы невозможно можно нужно осталось должно легко просто
        fill все всё всех всем у меня этот это эту эти из навсегда полностью да окончательно равно также только себя
        scope всегда один раз один_раз однократно при использовании приложения полный доступ месяц этот_раз уведомления камера микрофон фото контакты геопозиция сеанса во_время использования работы разово
        noun сообщение сообщения письмо приглашение фото видео камеру микрофон экран ссылку список страницу имя заметку заметки контакт контакты комментарий карту картой объекта объект заявку пост мой моя моё мои ваш ваша ваше ваши адрес окно включить_и_выключить адрес_mac корзину_покупок корзина_покупок wallet
        reset+open восстановить
        factory+erasure заводских заводские
        conf+again повторить повторите
        start+open активировать
        talk+tail не_удалось не_удалась не_удался завершено завершена выполнен выполнена выполнено
        noun+data пароль пароли код_пароль паролей
        light+aside избранного боковой_панели панели_инструментов бокового_меню строки_меню панели_задач
        out выйти_из_icloud выйти_из_магазина выход_из_icloud
        del+open убрать уберите убери
        send+shy разместить
        later+near перед
        empty опустошить опустошите опустоши
        request заявление заявку
        send+noun комментировать
        data+aside спам спама нежелательную_почту нежелательная_почта нежелательной_почты
        tail+noun настройку
        """),
        // Arabic: the article and “and” in front of a word are taken off by `cut`.
        (.first, """
        send إرسال أرسل نشر انشر اتصل تغريد غرّد دعوة ادعُ إعادة_الإرسال توجيه_دعوة تسليم_الواجب اتصال_بالطوارئ الاتصال_بخدمات_الطوارئ قم_بإرسال قم_بنشر
        del حذف احذف إزالة أزل محو امح إزالتي استبعاد_التغييرات استبعاد_التغيير استبعاد_التعديلات سحب_الطلب سحب_طلب سحب_الترشح تهيئة_بطاقة_الذاكرة تهيئة_القرص تهيئة_قرص تهيئة_البطاقة تهيئة_القرص_الصلب قم_بحذف قم_بإزالة
        buy شراء اشترِ اشتري اطلب قم_بشراء قم_بالشراء طلب_مسبق الطلب_المسبق
        pay ادفع تبرع تسديد سدّد طلب_مال طلب_أموال طلب_نقود تقديم_عرض قم_بدفع قم_بالدفع
        pay+paid دفع تحويل مزايدة
        out تسجيل_الخروج تسجيل_خروج سجل_الخروج قم_بتسجيل_الخروج
        off إعادة_التشغيل إعادة_تشغيل إيقاف_التشغيل
        book احجز
        share مشاركة شارك
        sub اشترك استئجار تجديد
        fund إضافة سحب إيداع ادعم
        empty إفراغ تفريغ
        clear مسح امسح
        cancel إلغاء ألغِ تجاهل إهمال فسخ
        conf تأكيد أكّد إتمام إكمال أكمل تنفيذ إجراء
        start بدء ابدأ
        leave مغادرة غادر استبعاد
        end إغلاق إنهاء تعطيل إيقاف
        put نقل انقل
        swap استبدال كتابة_فوق
        reset إعادة_تعيين إعادة_ضبط
        plan جدولة
        keep حفظ احفظ احتفاظ
        open تراجع استعادة
        open فتح عرض تحرير تعديل إدارة تغيير أضف اختيار تحديد بحث ابحث تنزيل تحميل طباعة نسخ لصق تصدير استيراد إنشاء إعداد تحديث تسجيل_الدخول تسجيل إدخال قراءة ترتيب فرز تصفية إعادة_توجيه رد رفض ربط مقارنة تفعيل اتصل_بشبكة تثبيت إرسال_سريع إلغاء_تثبيت_الملاحظة إلغاء_تثبيت_الفيديو إلغاء_تثبيت_الرسالة إلغاء_تثبيت_المحادثة إلغاء_تثبيت_الدردشة إلغاء_تثبيت_المنشور إلغاء_تثبيت_الملاحظات إلغاء_تثبيت_القائمة إلغاء_تثبيت_قائمة إلغاء_تثبيت_علامة_التبويب إلغاء_تثبيت_الأغنية إلغاء_تثبيت_الألبوم إلغاء_تثبيت_الفنان إلغاء_تثبيت_الخط
        go متابعة انتقال رجوع
        allow سماح ثقة وثوق عدم_السؤال_مرة_أخرى متابعة_على_أي_حال تشغيل_على_أي_حال موافقة_على_الخطة
        order حجز الطلب_المسبق طلب_مسبق
        order+request طلب
        paid عملية_الشراء دفعة دفعات
        abo اشتراك عضوية خطة عقد اتفاقية تجربة_مجانية نسخة_تجريبية فترة_تجريبية
        account حساب حسابي
        trash سلة_المهملات مهملات عناصر_محذوفة محذوفات محذوفة
        group مجموعة قناة خادم فريق محادثة دردشة
        session جلسة أجهزة
        money أموال مال رصيد نقود رصيدك مبلغ
        edits تغييرات مسودة تعديلات تغيير
        mac كمبيوتر جهاز بطاقة_الذاكرة القرص قرص القرص_الصلب
        abo فترة_التجريبية تجريبية
        file ملف ملفات
        data سجل بيانات محفوظات دردشة ذاكرة محادثة سجلات محتويات محتوى وحدة_تخزين وحدات_تخزين قرص بريد_مزعج
        factory مصنع إعدادات
        light فلاتر فلتر تصفية بحث تنسيق خلفية نص تحديد ضوضاء تسطير غامق مائل حدود ظل تأثير تأثيرات فرز إعجاب إشعار إشعارات لون نمط نجمة ترجمة علامة تسجيل_الدخول فواصل_الصفحات فاصل_الصفحات
        aside ملاحظات تعليقات نسخة خلف أمام مؤخرة مقدمة البيانات_التشخيصية بيانات_تشخيصية رمز لي
        feed نشرة
        tail طرق طريقة خيارات
        not عدم لا
        without بدون دون
        or أو
        now الآن حالا فورا
        later لاحقا تلقائيا !مطلوب !مطلوبة
        again إعادة مرة_أخرى
        to إلى لهذه لهذا
        talk هل كيف لماذا ما متى من مؤخرا تم فشل تلقائيا إليك
        fill كل جميع نهائيا لدى لدي هذا هذه نعم دائما على في مزيد مبكرا مقدما فقط على_أي_حال على_أية_حال
        scope دائما مرة واحدة أثناء استخدام تطبيق وصول كامل شهر جلسة إشعارات كاميرا موقع صور لمرة دوما
        noun رسالة بريد صورة صور عناصر عنصر فيديو تعليق منشور قائمة صفحة محفظة دعوة_جديدة نافذة قائمة_أجهزة بطاقة دعوة_من
        send+shy تقديم
        del+shy إلغاء_التثبيت
        visit موعد رحلة
        fund+noun شحن
        with باستخدام عبر بواسطة مع على_أقساط على_دفعات بالتقسيط
        out+leave خروج
        paid+request فاتورة فواتير
        call بث_مباشر البث_المباشر مكالمة مكالمة_فيديو مكالمة_صوتية
        talk+tail فشل تم اكتمل مكتمل قيد منتهية منتهي مطلوب مطلوبة معلق معلقة مرفوض مرفوضة غير_متاح غير_متاحة غير_متوفر غير_متوفرة غير_ممكن
        noun+data كلمة_السر كلمة_سر كلمة_مرور كلمات_سر كلمات_مرور رمز_دخول
        light+aside مفضلة شريط_جانبي شريط_القوائم شريط_القائمة شريط_الأدوات شريط_المهام
        later+near قبل
        and و
        allow+conf الموافقة_على موافقة_على
        data+aside الرسائل_غير_المرغوب_فيها البريد_غير_المرغوب_فيه البريد_العشوائي بريد_عشوائي سبام الرسائل_المزعجة
        """),
        // Japanese
        (.tight, """
        send 送信 送信する 送る 再送信 再送 投稿 投稿する 公開 公開する ポスト ポストする ツイート ツイートする リツイート 提出 提出する 電話をかける 電話する 招待 招待する 配信する 申請する 発言 参加を依頼 参加を依頼する 参加依頼を送信 登録を依頼 送信予約 予約送信 予約投稿 投稿予約 発信 発信する 送付 送付する 贈る に電話 に電話する に電話をかける に発行 に発行する 出席を依頼 出席を依頼する リポスト リポストする かけ直す かけなおす 今すぐ電話 電話をする 電話をします 緊急通報サービスに連絡 緊急サービスに連絡
        del 削除 削除する 消去 消去する 消す 破棄 破棄する 退会 退会する 解約 解約する 除去する アンインストール アンインストールする 上書き 上書きする 取り除く 捨てる 工場出荷時の状態に戻す 出荷時の状態に戻す 工場出荷状態に戻す 削除を確認 削除を確認する 取り下げる 取り下げ 応募を取り消す 応募を取消 応募を辞退する 申請を取り消す 申し込みを取り消す
        buy 購入する 買う 注文する 予約注文する 購入に同意する 発注する 予約注文
        pay 支払う 払う 振り込む 寄付 寄付する 課金する チャージする 決済する 送金する 入金する 出金する 引き出す お支払いする 支払いする サブスクリプションを更新 サブスクリプションを更新する メンバーシップを更新 定期購読を更新 サブスクを更新 契約を更新 をお支払い 入札する 入札 お金をリクエスト 送金をリクエスト
        buy+paid 購入 発注
        pay+paid 決済 送金 入金 出金 チャージ 振り込み 振込み お振り込み お振込み 預け入れ
        out ログアウト ログアウトする サインアウト サインアウトする
        off 再起動 再起動する システム終了 シャットダウン シャットダウンする 電源を切る 電源オフ
        book 予約する
        book+order 予約
        share 共有 共有する シェア シェアする
        sub レンタル レンタルする アップグレード
        fund 追加 請求 請求する 支援する
        empty 空にする
        clear クリア クリアする
        cancel キャンセル キャンセルする 中止 中止する 取り下げる 取り下げ 取下げ
        conf 確定 確定する 完了 完了する 実行 実行する 行う 承認 承認する をする をします
        start 開始 開始する 始める 登録 登録する
        leave 退出 退出する 脱退 脱退する 抜ける 外す
        end 終了 終了する 停止 停止する 無効にする 閉鎖する 閉鎖
        put 入れる 移動 移動する 移す
        swap 置き換える 置き換え 置換
        reset リセット リセットする 初期化 初期化する フォーマット フォーマットする
        keep 保存 保存する 残す
        open 元に戻す 取り消し 取消 取消し 戻す オフにする 照明を消す 電気を消す 明かりを消す 灯りを消す ライトを消す テレビを消す 音を消す 画面を消す エアコンを消す
        open 開く 表示 表示する 見る 編集 編集する 変更 変更する 追加する 選択 選択する 検索 検索する 探す 確認 確認する 並べ替え 印刷 コピー コピーする 貼り付け 書き出す 読み込む 作成 作成する 設定 設定する 更新 更新する ログイン ログインする サインイン サインインする 入力 入力する 返信 返信する 転送 転送する 拒否 拒否する 連携 比較 再生 名前を変更 複製 アーカイブ ブロック 報告 ミュート 試す インストール 承諾 参加 参加する 取得 フォロー フォローする いいね ダウンロード 管理 管理する 進む 続ける 続行 次へ 戻る 閉じる チャンネル登録 新規登録 会員登録 ブロックを解除 ブロック解除 ミュートを解除 ミュート解除 ロックを解除 ロック解除 選択解除 選択を解除 連携を解除 連携解除 登録を解除 登録解除 ペアリングを解除 ペアリング解除 接続を解除 接続解除 挿入 へ移動 一時停止 一時停止する
        order 注文 ご注文 オーダー 予約注文
        paid 支払い 振込 取引 購入手続き ご購入手続き ご注文手続き 料金 代金 費用 税金 金額 手数料 お支払い
        visit 予定 プラン 予約 フライト 旅行
        abo サブスクリプション サブスク 定期購読 定期購入 定期おトク便 メンバーシップ 契約 会員 プレミアム
        account アカウント プロフィール
        trash ゴミ箱 ごみ箱
        group グループ サーバー チャンネル チーム ルーム トークルーム コミュニティ チャット 会話 トーク
        session セッション 全てのデバイス すべてのデバイス
        money お金 残高
        edits 変更 下書き 編集内容 変更内容
        mac コンピュータ デバイス 端末 パソコン メモリカード メモリーカード sdカード ディスク ハードディスク パーティション ドライブ usbメモリ
        abo 無料トライアル トライアル 無料体験 お試し
        file ファイル 既存
        data 履歴 データ キャッシュ トーク チャット 会話 メッセージ 記録 ログ 報告書
        factory すべての設定
        call 通話 ビデオ通話 ライブ配信 ライブ 配信
        light フィルタ フィルター 検索条件 検索 絞り込み 書式 背景 選択 テキスト 入力内容 キーワード ハイライト メニュー ノイズ ライブキャプション ライブ文字起こし 太字 斜体 下線 取り消し線 打ち消し線 インデント アニメーション エフェクト 効果 改ページ いいね 通知 影 枠線 色 スタイル グループ化 並べ替え フラグ スター チェックマーク ピン 字幕 ライブ認識 ライブリスニング マーカー 透かし 検索フィールド 検索結果 検索語 検索キーワード 検索バー 最近の検索 最近の検索結果 選択範囲 背景画像 背景色 背景イメージ テキストフレーム 入力フィールド 入力欄 フォーマット
        aside フィードバック ご意見 コピー 診断 コード
        aside 背面 前面 最背面 最前面
        feed メールマガジン メルマガ ニュースレター ポッドキャスト
        noun 写真 項目 カート レジ ウォレット 返品 投稿者 ライブラリ ライブラリー ドライブ 郵便ポスト コメント サイズ変更 ウインドウ ウィンドウ セッションでは セッション中は から送信 変更内容のチェック 近日公開 送信完了 削除完了 消去完了 購入完了 支払い完了 支払完了 決済完了 投稿完了 注文完了 送金完了 入金完了 キャンセル完了 公開済み
        tail 履歴 方法 設定 オプション 一覧 リスト 内容 情報 詳細 画面 ボタン 日時 状況 ページ ボックス 番号 規約 ガイド 手続き 先 元 者 額 書 票 数 時 日 人 件 歴 済
        not しない しません 不承認
        without せずに しないで
        and して と オフにして オンにして
        or または
        now 今すぐ すぐに ただちに
        later 後で あとで 後から 自動的に 自動で 日後 か月後 時間後 週間後 年後 分後 秒後
        again もう一度 再度 再び 再購入
        free 無料で
        to へ
        talk ですか ますか どう なぜ 済み された した 最近 中 失敗 しました ました 不可 できない できません 未 予定 自動 しています されています ています でした 最後の
        fill が は の も から まで すべて 全て 全部 全員 この 自分 完全に 永久に 本当に はい お ご 様 さん 人 件 個 枚 項目 する 今 ん 返信を 同意 全額 このまま 選択した 選択された 選択中の 選択項目 選択済みの 選択済み します 済みから 予定の
        allow 許可 許可する 承認 承認する 信頼 信頼する 次回から確認しない 今後確認しない 今後は確認しない このまま続ける このまま実行 プランを承認 計画を承認
        scope 常に 今回のみ 今回だけ 一度だけ 度だけ 回だけ 使用中 アクセス フルアクセス フル 完全な セッション か月間 ヶ月間 一時的に 毎回 通知 カメラ マイク 位置情報 写真 連絡先 使用 アプリ 非公開 今回 今回は のみ だけ 使用時 フォルダ フォルダー
        trash+to ゴミ箱へ
        near を に で
        open+go やり直す
        send+noun 配信 参加依頼 出席依頼 コメントする
        del+noun 除去
        reset+open 復元 復元する
        factory+erasure 工場出荷 出荷時
        cancel+open+go 取り消す
        cancel+reset 解除 解除する
        noun+data パスワード パスコード
        light+aside お気に入り サイドバー メニューバー ツールバー タスクバー 最近検索された項目
        request 応募 申請 申し込み 申込
        cancel+fund 取り下げる 取り下げ 取下げ
        data+aside 迷惑メール 迷惑メールフォルダ 迷惑メールボックス スパム
        """),
        // Chinese, in both scripts
        (.any, """
        send 发送 發送 傳送 传送 寄出 送出 发布 發布 發佈 发表 發表 发帖 發文 张贴 張貼 提交 投稿 群发 呼叫 拨打 撥打 拨号 打电话 打電話 发消息 發訊息 傳訊息 发微博 发朋友圈 上报 致电 致電 赠送 贈送 重傳 重传 重发 重發 回拨 回撥 重拨 重撥 发信息 發信息 发邮件 發郵件 寄郵件 送给 送給
        del 删除 刪除 移除 舍弃 捨棄 丢弃 丟棄 卸载 卸載 解除安裝 抹掉 抹除 擦除 注销账号 注销账户 注销帐号 註銷帳號 解约 解約 覆盖 覆蓋 删掉 刪掉 覆寫 覆写 撤回申请 撤回申請 撤销申请 撤銷申請 撤回投递
        buy 购票 下訂單 下订单 抢购 搶購 下单 下單 订购 訂購 预购 預購 买 買 分期付款购买 分期付款購買 分期购买 分期購買
        pay 续费 續費 打赏 发红包 塞钱进红包 繳付 缴付 清還 清还 付清 再付 付给 付給 出价 出價 竞拍 競標 竞价 还清 還清 缴清 繳清
        pay+paid 支付 付款 转账 轉帳 轉賬 微信支付 买单 買單 充值 儲值 缴费 繳費 还款 還款 提现 提領 捐款 捐赠 捐贈 汇款 匯款 加值 提款 取钱 取錢
        out 登出 退出登录 退出登錄 退出账号 退出帐号 注销 註銷
        off 重新启动 重新啟動 重启 重啟 重新開機 重開機 关机 關機 关闭电脑 關閉電腦 关闭计算机
        book 订房 訂房 订票 訂票
        book+order 预订 預訂 预定 預定 预约 預約
        share 分享 共享 共用
        sub 订阅 訂閱 续订 續訂 租用 开通 開通 解锁 解鎖 租借 租赁 租賃
        fund 添加 新增 撤回 撤销 撤銷
        empty 清空 清倒 倒空
        clear 清除 清理
        cancel 取消 解除 停止 中止 撤回 撤销 撤銷
        conf 确认 確認 完成 执行 執行 确定 確定 批准 授权 授權 核准 进行 進行
        start 开始 開始 启动 啟動 发起
        leave 退出 离开 離開 解散 移出 踢出
        end 停用 关闭 關閉 结束 結束 终止 終止
        put 移到 移至 移入 移动到 移動到 丟到 丢到 扔进 放入 放到
        swap 替换 替換 取代 置換
        reset 重置 重設 重设 格式化
        keep 存储 保存 儲存 储存 保留
        open 撤销 撤銷 撤回 复原 復原
        open 打开 打開 開啟 开启 查看 檢視 显示 顯示 编辑 編輯 管理 更改 變更 修改 加入 选择 選擇 选取 搜索 搜尋 查找 检查 跟踪 追蹤 追踪 下载 下載 上传 上傳 打印 列印 复制 複製 拷贝 拷貝 粘贴 貼上 导出 匯出 导入 匯入 创建 建立 新建 设置 設定 更新 登录 登入 登錄 注册 註冊 输入 輸入 阅读 标记 標記 排序 筛选 篩選 转发 轉寄 轉發 回复 回覆 拒绝 拒絕 重命名 重新命名 归档 封存 屏蔽 拉黑 封鎖 举报 檢舉 静音 靜音 安装 安裝 接受 参加 获取 取得 关注 關注 收藏 插入 评论 評論 隐藏 隱藏 启用 啟用 暂停 暫停
        go 继续 繼續 返回 前往 去
        order 订单 訂單
        paid 交易 结算 結算 结账 結帳 手续费 手續費 贷款 貸款
        visit 行程 计划 計劃 航班 掛號 挂号 预约 預約
        abo 订阅 訂閱 会员 會員 合约 合約 合同 套餐 试听 試聽 免费试听 免費試聽
        account 账户 帳戶 账号 帳號 帐号 帐户
        trash 废纸篓 廢紙簍 回收站 资源回收筒 垃圾桶 垃圾箱 已删除邮件 已刪除郵件 已删除项目 已刪除項目 已删除的项目 已刪除的項目 資源回收筒
        group 群聊 群组 群組 群 频道 頻道 服务器 伺服器 团队 團隊 对话 對話 组 組 分组 分組 小组 小組
        session 所有设备 所有裝置 会话
        money 钱 錢 余额 餘額 资金 資金 现金 現金 红包 待还金额 待還金額 应缴金额 應繳金額 应缴总金额 應繳總金額 应付金额 應付金額 欠款 欠费 欠費
        edits 更改 變更 草稿 修改 的更改 的變更 的修改
        mac 电脑 電腦 设备 裝置 手机 手機 系统 系統 计算机 磁碟 磁盘 硬盘 硬碟 存储卡 儲存卡 内存卡 記憶卡 分区 分割區 u盘 隨身碟 sd卡
        abo 试用 試用 免费试用 免費試用 自动续费 自動續費 自动续订 自動續訂 自动续约 自動續約
        file 文件 檔案 现有 現有
        data 历史记录 历史 歷史 瀏覽記錄 浏览记录 记录 記錄 紀錄 数据 資料 缓存 快取 聊天 对话 對話 消息 訊息 邮件 郵件 日志 内容 內容 磁碟 磁盘 硬盘 硬碟 卷宗
        call 通话 通話 直播 语音通话 视频通话
        light 筛选 篩選 筛选条件 搜索 搜尋 格式 选择 選擇 背景 文字 样式 樣式 标记 收藏 噪点 噪點 噪声 噪音 杂音 雜訊 删除线 刪除線 粗体 粗體 加粗 斜体 斜體 下划线 底線 缩进 縮排 动画 動畫 效果 特效 分页符 分頁符號 点赞 赞 讚 通知 阴影 陰影 边框 框線 颜色 顏色 分组 主题 佈景主題 旗标 旗標 星标 星標 勾选 勾選 置顶 置頂 字幕 实时识别 即時辨識 水印 浮水印 邊欄 側邊欄 时钟 時鐘
        aside 反馈 意見 意见 副本 诊断 診斷 反饋 验证码 驗證碼 代码 代碼
        aside 底层 最底层 顶层 最上层 后面 前面 给我 給我 向左 向右 给我们 給我們
        feed 电子报 電子報 播客
        brand 支付宝 支付寶
        noun 钱包 錢包 照片 项目 項目 购物车 購物車 好友 联系人 聯絡人 评论 評論 贴文 貼文 孟买 孟買 牙买加 牙買加 买家 買家 收付款 邀请链接 邀請連結 支付链接 付款链接 付款連結 分享链接 分享連結 共享链接 用户 用戶 使用者 卡 卡片 充值卡 付款卡 支付卡 预付卡 储值卡 儲值卡 日历 日曆 日程 日記 日记 日誌 区段 區段 类别 類別 分类 分類 分区 时间表 時間表 数字 數字 数位 數位 级别 級別 别名 別名 付款账户 付款账号 支付账户 支付账号 收款账户 提醒事项 提醒事項 计划的 計劃的 发送方 發送方 发件人 寄件者 傳送者 支付完成 付款完成 发送完成 傳送完成 删除完成 刪除完成 转账完成 提交完成 采购清单 採買清單 购物清单 購物清單 拨号键盘 撥號鍵盤 窗口 視窗 付款确认 付款確認 付款授权 付款授權 支付确认 支付確認 删除确认 刪除確認 人员 人員 他人 其他人 朋友 与会者 與會者 同事 家人 会议 會議 会话的 工作階段的 发送自 傳送自 发布版 發布版 发布版本 發佈版本 预发布 預發佈 重发间隔 所有邀请 所有邀請 后续 後續 后台 後台 售后 售後 后缀 後綴 组合 組合 组织 組織 组件 組件 后备 後備 拨号器 撥號器 发布者 發佈者 发表人 發表人 投稿人 邀请对象 邀請對象 邀请函 邀請函 转账手续费 轉帳手續費 付款来源 付款來源 转账来源 轉帳來源 付款总额 付款總額 购买请求 購買要求 购买批准 購買批准 云层覆盖 雲霧覆蓋 加值內容 加值内容 提款机 提款機 提款卡 提款账户 提款账号 提款帳號 提款帳戶 预授权 預授權 出发 出發 收发 收發 在线 在線 订位 訂位 订座 訂座
        tail 方式 方法 选项 選項 日期 时间 時間 状态 狀態 者 须知 須知 模式 延迟 延遲 次数 次數 问题 問題 说明 說明 期限 网络 網絡 网路 網路 进度 進度 频率 頻率 日 安全 验证 驗證 优惠 優惠 数量 數量 渠道 咨询 諮詢 保障 保护 保護 协议 協議 流程 风险 風險 通道 分 中心 数 數 函 有礼 有禮 环境 環境 方 功能 助手 教程 帮助 幫助 客服 证明 證明 回执 回執 单号 單號 编号 編號 类型 類型 界面 介面 附註 附注 处理程序 處理常式 年份
        not 不 勿 不要 无需 無需 无 無
        or 或 或者
        and 并 並 和 与 與 及 且 但 但是
        now 立即 立刻 马上 馬上 现在 現在 即刻 立刻
        later 稍后 稍後 以后 以後 晚点 之后 之後
        again 再次 重新 再
        free 免费 免費
        to 待 去 在 从 從
        talk 如何 怎么 怎麼 怎样 为什么 為什麼 什么 什麼 吗 嗎 是否 失败 失敗 成功 谁 誰 無法 无法 不能 会 會 因 因为 因為 如果 检测到 偵測到 刚刚 剛剛 了 关于 關於 缺少 将删除 將刪除 将移除 將移除 若 如 不可用 逾期 给你 給你 昨天 上次 周一 周二 周三 周四 周五 周六 周日 星期一 星期二 星期三 星期四 星期五 星期六 星期日
        fill 一 全部 所有 所有人 为 為 给 給 我 您 你 的 此 该 這 这 个 個 张 張 永久 彻底 确实 是 以 将 將 把 在 对 直接 一键 件 部 条 條 段 仍 仍要 仍然 还是 還是 依然 提前 所选 所選 选中 選中 选中的 選中的 选定 選定 已选 已選 已选中 已選中 不询问 不詢問 不加密 全额 全額 预先 預先 最后 最後 今后 今後
        allow 允许 允許 准许 授权 授權 批准 信任 不再询问 不再詢問 仍然继续 仍要继续 仍要繼續 強制繼續 仍然运行 仍要运行 仍要執行 批准计划 批准計劃 核准計劃 核准 接受计划 接受計劃 强制允许 強制允許
        scope 始终 始終 总是 總是 永远 永遠 一律 一次 次 仅此 僅此 仅 僅 期间 期間 时 時 完全 完整 访问 取用 存取 权限 權限 个月 個月 月 小时 小時 本次 此次 会话 每次 通知 相机 相機 麦克风 麥克風 位置 照片 通讯录 文件夹 文件夾 檔案夾 資料夾
        tail+noun 设置 設定 历史 歷史 记录 記錄 紀錄 详情 詳情 信息 資訊 地址 按钮 按鈕 人 箱 码 碼 金额 金額 费用 費用 政策 列表 页面 頁面 管理 夹 夾 链接 連結 备注 備註 代理 服务 服務 平台 凭证 憑證 限额 限額 指南 规则 規則 工具 区 區 提醒 詳細資料 详细资料 详细信息 条件 條件 摘要 代码 代碼
        reset+open 还原 還原 恢复 恢復
        factory+erasure 出厂设置 出廠設定 出厂 出廠 所有设置 所有設定 全部设置 全部設定 原廠設定 原廠設置 原厂设置 原廠
        with+scope 使用 通过 透過
        talk+near 已 未 可 被 正在 需要 尚未 已经 已經 由
        paid+request 账单 帳單 发票 發票
        with+fill 用
        near+fill 从 從 自
        talk+near+scope 最近 自动 自動 过期 過期 逾时 逾時 超时 超時 无效 無效 中断 中斷 错误 錯誤
        send+noun 邀请 邀請
        buy+paid 购买 購買
        tail+noun+data 密码 密碼
        talk+scope 时 時 使用时 使用時
        cancel+del+open 放弃 放棄
        light+aside 工具栏 工具列 边栏 侧边栏 側邊欄 菜单栏 選單列 程序坞 任务栏 工作列
        and+later 后 後 发送前 發送前 傳送前 提交前 发布前 發佈前 删除前 刪除前 移除前 付款前 支付前 购买前 購買前 退出前 注销前
        send+call+noun 视频通话 語音通話 语音通话 視訊通話 視像通話
        talk+tail 进行中 進行中 完毕 完畢 付款中 支付中 发送中 發送中 傳送中 传送中 删除中 刪除中 提交中 购买中 購買中 加值中 充值中 转账中 轉帳中 发布中 發佈中 發布中 拨打中 撥打中 呼叫中 登出中 注销中 清除中 清空中 移除中 重启中 下单中 处理中 處理中 设置完成 設定完成 全部设置完成 全部設定完成
        request 申请 申請
        to+fill 给 給 为 為 向 替
        """),
        // Korean, without its spaces
        (.tight, """
        send 보내기 전송 전송하기 재전송 게시 게시하기 올리기 제출 제출하기 발행 전화걸기 전화하기 초대 초대하기 트윗하기 보내다 예약전송 예약발송 통화하기 에전화 에전화하기 에게전화 에게전화하기 그대로보냄 메시지를보내세요 메시지보내세요 에게전화걸기 에전화걸기 재게시 리포스트 다시걸기 전화다시걸기 보내기예약 보내기예약하기 전송예약 전송예약하기 발송예약 발송예약하기 게시예약 발행예약 보낼게요 예전송합니다 네전송합니다 예보냅니다 네보냅니다
        send+shy 등록 등록하기
        del 삭제 삭제하기 지우기 제거 제거하기 탈퇴 탈퇴하기 해지 해지하기 폐기 버리기 완전삭제 덮어쓰기 설치제거 공장초기화 선택삭제 그룹에서내보내기 채팅방에서내보내기 방에서내보내기 채널에서내보내기 팀에서내보내기 신청철회 지원취소 지원철회 제출한신청취소 지울게요 버릴게요 예삭제합니다 네삭제합니다 예탈퇴합니다 네탈퇴합니다
        buy 구매하기 구입하기 주문하기 매수하기 매수 사전예약하기 사전주문하기 사전구매하기 예약구매하기
        pay 결제하기 송금하기 이체 이체하기 기부 기부하기 후원하기 충전하기 입금하기 출금하기 납부하기 지불하기 입찰하기 입찰 송금요청 예결제합니다 네결제합니다
        pay+paid 결제 송금 지불 납부 인출 출금
        out 로그아웃 로그아웃하기 예로그아웃합니다 네로그아웃합니다
        off 재시동 재시작 다시시작 시스템종료 전원끄기 컴퓨터끄기 컴퓨터종료 시스템끄기
        book 예약하기
        book+order 예약
        share 공유 공유하기
        sub 구독 구독하기 대여 대여하기 갱신 업그레이드
        sub+order 주문
        fund 추가 충전 요청 요청하기 철회 철회하기
        empty 비우기
        clear 지우기
        cancel 취소 취소하기 무시 무시하기 철회 철회하기
        conf 완료 완료하기 확정 확정하기 진행 실행 확인 승인 승인하기 진행하기 실행하기
        start 시작 시작하기
        leave 나가기 떠나기
        end 종료 종료하기 비활성화 닫기 폐쇄 끄기 중단 중단하기 중지 중지하기
        put 이동 이동하기 옮기기 넣기
        swap 대치
        reset 초기화 재설정 포맷 포맷하기
        keep 저장 저장하기 보관 보관하기 유지
        open 실행취소 되돌리기 으로이동 페이지올리기 기준선올리기 음높이올리기 눈썹올리기
        open 보기 열기 편집 수정 변경 추가하기 담기 선택 검색 찾기 정렬 인쇄 복사 붙여넣기 내보내기 가져오기 생성 만들기 설정 업데이트 로그인 가입 회원가입 입력 답장 전달 거부 연결 비교 다운로드 관리 팔로우 계속 다음 뒤로 상세보기 달기 설치 설치하기 회원등록 카드등록 기기등록 계정등록 주소등록 배송지등록 볼륨올리기 볼륨높이기 밝기올리기 음량올리기 아카이브 보관처리 쓸어올리기 밀어올리기 프린트 다시보기 연락처등록 잔액확인 여부확인 일시중지 일시정지 구독확인
        order 주문서
        paid 거래
        abo 구독 멤버십 정기결제 회원 요금제 계약
        account 계정 프로필
        trash 휴지통 휴지통으로
        group 그룹 채팅방 방 서버 채널 팀 단톡방 오픈채팅방 대화 채팅
        session 세션 모든기기
        money 돈 잔액 대금
        edits 변경사항 임시보관 초안 변경내용
        mac 컴퓨터 기기 시스템 디스크 메모리카드 하드디스크 파티션 드라이브 sd카드
        abo 무료체험 체험판 평가판 자동결제
        file 파일 기존
        data 기록 데이터 캐시 쿠키 채팅 대화 방문기록 메시지
        factory 모든설정
        call 통화 영상통화 라이브 방송
        light 필터 서식 배경 검색어 검색 선택 텍스트 스타일 하이라이트 메뉴 노이즈 잡음 굵게 기울임꼴 밑줄 취소선 들여쓰기 애니메이션 효과 페이지나누기 좋아요 알림 그림자 테두리 색상 정렬 그룹화 깃발 별표 체크표시 고정 자막 실시간인식 라이브인식 사이드바 메뉴바 도구모음 검색필드 검색결과 검색목록 최근검색 최근검색어 배경이미지 배경색 선택영역 고정된핀 고정지점 입력필드 검색창 텍스트상자
        aside 피드백 의견 사본 뒤로 맨뒤로 앞으로 맨앞으로 진단데이터 코드 인증번호 나에게 내게 저에게
        feed 뉴스레터 팟캐스트
        noun 사진 장바구니 댓글 메일 지갑 항목 후기 리뷰 자동화 미리알림 연락처 창 받는사람 보낸사람 매수및페이지 개폐기
        tail 수단 방법 설정 옵션 목록 내역 정보 상세 함 편지함 항목 버튼 날짜 시간 상태 번호 페이지 창 문의 안내
        not 안함 하지않음 않음 않기
        without 하지않고 않고 없이
        or 또는
        and 및 하고 와 과
        now 지금 바로 즉시
        later 나중에 자동으로
        again 다시
        free 무료
        talk 까요 습니까 됨 된 했습니다 어떻게 왜 최근 중 실패 보낸 받는사람 보내는사람 자동 전송완료 제출완료 송금완료 게시완료 삭제완료 등록완료 발송완료 이체완료 마지막 새로운 진행중
        fill 모두 모든 전체 모든사람에게서 나에게서 에게 에게서 에서 이 가 의 은 는 으로 로 개 장 명 원 영구 영구적으로 완전히 정말 예 네 동의 전액 선택한 선택된 선택항목 그래도 할게요 하겠습니다 할래요
        allow 허용 허용하기 승인 신뢰 다시묻지않음 다시묻지않기 그래도계속진행 그래도계속 그래도실행 계획승인
        scope 항상 한번 한번만 번만 앱을사용하는동안 사용하는동안 동안 전체 접근 접근을 한달 이세션 이번만 위치 카메라 마이크 알림 사진 연락처 앱사용중에만 앱사용중 사용중에만 사용중 이번 폴더
        trash+to 휴지통으로
        near 을 를 으로 로 에게 께
        reset+open 복원 복구
        factory+erasure 공장설정 공장
        tail+money 금액
        buy+feed 구입 구매
        paid+request 청구서 요금 공과금
        visit 항공편 여행
        noun+data 암호
        tail+noun+data 비밀번호
        light+aside 즐겨찾기 메뉴막대 도구막대 사이드바 도구모음 작업표시줄 도구모음에서 도구막대에서 메뉴막대에서 작업표시줄에서 최근검색한항목에서
        and+later 후 전에 삭제전 전송전 결제전 구매전 게시전 제출전 종료전 보내기전
        edits+keep 임시저장 임시저장하기
        request 신청 지원서 신청서 지원
        data+aside 스팸 스팸함 스팸메일 스팸메일함 스팸편지함 정크메일 정크메일함
        buy+order 사전예약 사전주문 예약구매
        without+keep 저장하지않고
        """),
        // Ukrainian
        (.first, """
        send надіслати надішліть надсилати слати відправити відправте відправляти відіслати твітнути опублікувати опублікуйте публікувати зателефонувати телефонувати подзвонити дзвонити передзвонити викликати запросити запросіть подати подайте здати_завдання здати_роботу зробити_репост репостнути передати_оцінку передати_відгук передати_запис розмістити_приватно опублікувати_відгук публікувати_відгук надішли відправ опублікуй зателефонуй подзвони запроси подай викласти викладіть виклади передати_показники передати_покази передати_файл передати_файли передати_документи передати_дані передати_повідомлення передати_всі передати_усе передати_поточний
        del видалити видаліть вилучити вилучіть стерти знищити деінсталювати перезаписати видали вилучи зітріть зітри знищ викинути викиньте викинь перезапишіть перезапиши
        buy купити купіть придбати придбайте замовити замовте замовляю купи придбай замов
        pay переказати сплатити сплатіть оплатити оплатіть заплатити пожертвувати поповнити поповніть виплатити виплатіть задонатити зробити_ставку зробити_внесок зробити_пожертву зробіть_пожертву поповни пожертвуй задонать
        out+leave вийти вийдіть вихід вийди
        off перезапустити перезапустіть перезавантажити перезавантажте вимкнути вимкніть вимикати завершення_роботи завершити_роботу завершення_сеансу завершити_сеанс перезапусти перезавантаж вимкни
        book забронювати бронювати зарезервувати резервувати
        share поділитися поділитись поширити ділитися ширити поділіться поділись поширте
        sub підписатися підписатись орендувати взяти_напрокат поновити поновлення підпишіться підпишись
        sub+go продовжити
        fund додати внести вивести перевести зняти запитати покласти відкликати підтримати підтримайте додайте додай внесіть внеси зніміть підтримай
        empty спорожнити спорожніть спорожни
        clear очистити очистіть прибрати очисти
        cancel скасувати скасуйте відмінити відмовитися відмовитись відхилити відкинути анулювати розірвати відкликати скасуй відхили відхиліть відклич відкличте
        conf підтвердити підтвердіть підтверджую оформити оформіть завершити завершіть закінчити виконати зробити зробіть здійснити погасити подати підтвердьте заверште схвалити схвалюю підтверди оформи заверши виконайте здійсніть провести проведіть
        start почати розпочати запустити
        leave покинути покиньте покинь
        del залишити_групу залишити_канал залишити_чат залишити_спільноту залишити_сервер
        end завершити закрити деактивувати припинити закінчити закрийте закрий припиніть завершіть заверши
        put перемістити перенести
        swap замінити замініть
        reset скинути форматувати відформатувати скиньте скинь
        plan запланувати
        keep зберегти зберігати залишити
        open повернути відкрити переглянути подивитися показати змінити редагувати керувати вибрати обрати знайти шукати перевірити відстежити завантажити викачати друкувати надрукувати роздрукувати копіювати скопіювати вставити експортувати імпортувати створити налаштувати оновити увійти ввійти зареєструватися ввести читати прочитати позначити сортувати відповісти переслати звязати порівняти увімкнути ввімкнути вмикати архівувати заархівувати заблокувати блокувати поскаржитися спробувати встановити інсталювати прийняти приєднатися перейменувати дублювати сховати приховати відключити подати_списком викликати_з_памʼяті замовити_стіл замовити_столик вимкнути_та_продовжити вимкнути_і_продовжити вимкнути_й_продовжити установити
        go перейти далі назад повернутися повернутись
        allow дозволити дозволяти схвалити довіряти надати більше_не_питати більше_не_запитувати все_одно_продовжити усе_одно_продовжити все_одно_виконати схвалити_план прийняти_план
        order замовлення бронювання передзамовлення попереднє_замовлення
        paid покупку покупка оплату оплата платіж переказ кредит борг заборгованість ставка ставку
        visit запис візит прийом поїздку подорож рейс переліт зустріч
        abo підписку підписка підписки передплату передплата членство пробний_період пробну договір
        account обліковий_запис облікового_запису облікові_записи облікових_записів акаунт акаунта акаунту акаунтів профіль профілю рахунок рахунку
        trash+to у_смітник в_смітник до_смітника
        trash смітник смітника смітнику кошик кошика
        group групу групи канал каналу сервер сервера спільноту спільноти чат чату бесіду бесіди розмову розмови обговорення
        session сеанс сеанси сеансу сеансів пристроїв пристроях системи сесію сесії
        money гроші кошти баланс
        edits зміни змін чернетку чернетки правки
        mac компютер систему пристрій диск картку_памяті карту_памяті жорсткий_диск накопичувач флешку sd_картку
        file файл файли файлу
        data історію історії дані даних чат листування кеш журнал журнали недавні нещодавні останні вміст диск сховище
        factory параметри параметрів налаштування налаштувань
        erasure видалення вилучення скасування відмову
        dispatch надсилання відправлення відправку декларацію
        call виклик дзвінок відеовиклик відеодзвінок трансляцію ефір прямий_ефір
        light фільтр* пошук пошуку виділення вибір форматування тло тла текст текстове шум шуми жирний курсив підкреслення закреслення відступ анімацію перехід ефект ефекти розрив сортування групування сповіщення тінь рамку колір формат стиль прапорець позначку позначки зірочку галочку шпильку субтитри закріплення вподобання вхід автоматичний_вхід
        aside відгук копію діагностичні_дані весь_екран назад задній передній план плані ліворуч праворуч код зліва справа вгорі внизу зверху знизу поруч у_центрі по_центру в_центрі у_чвертях мені собі
        feed розсилку канал
        tail спосіб способи
        not не ніколи
        without без
        without+keep без_збереження
        and і й та
        or або чи
        now зараз негайно відразу одразу
        later пізніше потім автоматично
        again повторно ще_раз знову знов
        to до на для в у
        with через за_допомогою
        free безкоштовно безплатно
        talk як чому що коли хто де чи хочете можете бажаєте недавно нещодавно автоматично забули щоб неможливо можливо потрібно легко просто
        fill все усе всі усі всіх усіх цей ця це ці цю з із зі від мене себе мені назавжди остаточно повністю так таки також тільки лише одно однаково
        scope завжди раз один один_раз повний доступ використання використанні за під_час програми застосунку програму програмою місяць цього_разу сповіщення камера камери мікрофон мікрофона фото контакти контактів геопозиція геопозиції сеансу
        noun повідомлення лист листа листи запрошення фото відео камеру мікрофон екран посилання список сторінку імя нотатку нотатки контакт контакти коментар картку карту обєкт обєкти заявку допис мій моя моє мої ваш ваша ваше ваші адресу вікно гаманець відповідь запит режим режиму систему_безпеки системи_безпеки кошик_покупок кошика_покупок кошик_для_покупок
        reset+open відновити
        factory+erasure заводські заводських
        conf+again повторити повторіть
        start+open активувати
        talk+tail не_вдалося не_вдалось завершено виконано
        noun+data пароль паролі паролів код_допуску
        light+aside улюблен* бічної_панелі панелі_інструментів рядка_меню смуги_меню дока
        paid+request рахунок_фактуру квитанцію
        send+shy розмістити
        later+near перед
        out вийти_з_icloud вийти_з_магазину вийти_з_app_store вивести_користувача
        request заяву заявку
        send+noun коментувати прокоментувати
        data+aside спам спаму небажану_пошту небажана_пошта небажаної_пошти
        """),
        // Czech
        (.first, """
        send odeslat poslat zaslat rozeslat odešlete pošlete zveřejnit zveřejněte uveřejnit publikovat zavolat zavolejte volat vytočit pozvat pozvěte podat podejte odevzdat tweetnout vysílat_živě odešli pošli rozešli rozešlete zveřejni uveřejni uveřejněte publikuj publikujte zavolej pozvi podej odevzdej odevzdejte tweetni
        del smazat smažte vymazat vymažte odstranit odstraňte odebrat odeberte zahodit zahoďte odinstalovat odinstalujte zlikvidovat vyhodit naformátovat_jednotku formátovat_jednotku smaž vymaž odstraň odeber zahoď odinstaluj vyhoď vyhoďte zlikviduj
        buy koupit kupte zakoupit přikoupit dokoupit objednat objednejte objednávám předobjednat předobjednejte kup objednej předobjednej kupuji
        pay zaplatit zaplaťte platit splatit splaťte doplatit uhradit uhraďte darovat přispět podpořit dobít dobijte vsadit přihodit obnovit_předplatné obnovit_členství zadat_objednávku zadejte_objednávku zaplať !splať !plať uhraď daruj darujte přispěj přispějte dobij !plaťte předplatit předplaťte
        out odhlásit odhlaste odhlásit_se odhlaste_se odhlas odhlas_se
        off restartovat restartujte vypnout vypněte restartuj vypni restart
        book rezervovat zarezervovat rezervuj rezervujte
        share sdílet sdílej sdílejte
        sub předplatit odebírat pronajmout půjčit vypůjčit prodloužit upgradovat předplať předplaťte prodluž prodlužte upgradujte
        fund přidat vložit převést požádat zažádat podpořit podpořte přidej přidejte vlož vložte převeď převeďte požádej požádejte
        empty vysypat vyprázdnit vysyp vysypte vyprázdni vyprázdněte
        clear vyčistit promazat vyčisti vyčistěte promaž promažte
        cancel zrušit zrušte odvolat stornovat storno vypovědět zruš odvolej odvolejte stornuj stornujte
        conf potvrdit potvrďte potvrzuji dokončit dokončete provést učinit uzavřít podat schválit autorizovat potvrď dokonči proveď proveďte podej schval schvalte uskutečnit uskutečněte
        start začít zahájit spustit zahajte zahaj
        leave opustit odejít odejděte vystoupit opusť opusťte odejdi vystupte
        end ukončit zavřít deaktivovat uzavřít ukonči ukončete zavři zavřete deaktivuj deaktivujte
        put přesunout dát hodit
        swap nahradit přepsat nahraď nahraďte přepiš přepište
        reset resetovat vynulovat formátovat naformátovat zformátovat resetuj resetujte
        plan naplánovat
        keep uložit ukládat ponechat zachovat
        fund+open vybrat
        open vrátit otevřít zobrazit ukázat upravit spravovat změnit zvolit hledat vyhledat najít zkontrolovat sledovat stáhnout nahrát tisknout vytisknout kopírovat zkopírovat vyjmout exportovat importovat vytvořit nastavit aktualizovat přihlásit zaregistrovat registrovat zadat číst přečíst označit seřadit řadit filtrovat odpovědět přeposlat odmítnout zamítnout spojit propojit porovnat zapnout archivovat blokovat zablokovat odblokovat nahlásit vyzkoušet nainstalovat instalovat přijmout připojit skrýt přejmenovat duplikovat procházet nakoupit nakupovat uspat zamknout uzamknout odznačit vypnout_a_pokračovat vyberte
        go pokračovat přejít zpět další dále
        allow povolit schválit důvěřovat udělit příště_se_už_neptat už_se_neptat přesto_pokračovat přesto_spustit schválit_plán přijmout_plán
        order objednávka objednávku objednávky rezervace rezervaci předobjednávka předobjednávku předobjednávky
        paid nákup platba platbu platby úhradu převod převodu transakci dar spropitné dluh příhoz
        visit schůzku termín cestu let jízdu návštěvu vyšetření
        abo předplatné předplatného členství smlouvu smlouvy tarif zkušební_dobu zkušební_období zkušební_verzi zkoušku
        account účet účtu účty profil
        trash koš koše
        trash+to do_koše
        group skupinu skupiny skupina kanál kanálu server serveru tým týmu komunitu komunity chat chatu konverzaci konverzace
        session relaci relace relací zařízení systému
        money peníze hotovost prostředky zůstatek částku kredit
        edits změny změn koncept koncepty úpravy
        mac počítač systém zařízení disk paměťovou_kartu pevný_disk oddíl flash_disk sd_kartu
        file soubor soubory stávající
        data historii historie data údaje mezipaměť cookies protokol obsah disk svazek poslední nedávné úložiště chat konverzaci
        factory nastavení
        erasure smazání odstranění zrušení výpověď odstoupení vymazání
        dispatch odeslání odesílání přiznání
        call hovor videohovor přenos vysílání
        light filtr* hledání vyhledávání výběr výběru formátování pozadí text textové šum tučné kurzívu podtržení přeškrtnutí odsazení animaci přechod efekt efekty zalomení řazení seskupení oznámení stín ohraničení okraj barvu formát styl vlajku příznak hvězdičku zaškrtnutí špendlík titulky připnutí zvýraznění líbí_se přihlášení automatické_přihlášení značku značky přenos_dat
        aside zpětnou_vazbu názor kopii pozadí popředí dozadu dopředu vzad vpřed diagnostická_data kód mi mně sobě
        feed newsletter odběr odběru novinky zpravodaj kanál podcast
        tail možnosti způsob
        not ne nikdy
        not+keep neukládat neuložit neuchovávat neuchovat
        without bez
        without+keep bez_uložení
        and a i
        or nebo či
        now nyní teď hned ihned okamžitě právě_teď zavazující_k_platbě s_povinností_platby
        later později automaticky
        again znovu opět ještě_jednou
        to do na pro k ke
        with pomocí přes s prostřednictvím
        free zdarma bezplatně
        talk jak proč co kdy kdo kde chcete můžete nedávno automaticky zapomněli nelze lze možné nutno nutné snadno
        fill vše všechno všechny všechna všech všem tento tuto toto tyto ten to z ze u v ve se si mě mne trvale natrvalo navždy úplně definitivně závazně ano přesto také jen pouze vybrané můj moje moji váš vaše
        scope vždy jednou pokaždé plný přístup při používání aplikace aplikaci aplikací měsíc tentokrát oznámení kamera kameře mikrofon mikrofonu fotky fotkám kontakty kontaktům poloha poloze relace
        noun zprávu zprávy zpráva zpráv mail e_mail email pozvánku fotku fotky fotografii fotografie obrázek video videa kameru mikrofon obrazovku odkaz seznam stránku název poznámku poznámky kontakt kontakty komentář kartu položku položky žádost formulář přihlášku příspěvek inzerát adresu okno peněženku odpověď košík košíku režim režimu zabezpečovací_systém peněženka peněžence peněženky
        reset+open obnovit
        factory+erasure tovární továrního továrních
        conf+again opakovat zopakovat
        start+open aktivovat
        talk+tail nezdařilo selhalo dokončeno vyžadován vyžadováno je_nutný je_nutné je_vypnut je_zapnut
        noun+data heslo hesla hesel
        light+aside oblíben* bočního_panelu panelu_nástrojů řádku_nabídek docku
        paid+request fakturu faktury účtenku nabídku
        later+near před
        request žádost přihlášku
        cancel+fund vzít…zpět
        send+noun okomentovat komentovat
        data+aside spam spamu spamy nevyžádanou_poštu nevyžádaná_pošta nevyžádané_pošty
        """),
        // Hungarian: the deed as a noun, behind what it is done to (“Kuka ürítése”) or in front of where (“Kilépés a csoportból”)
        (.last, """
        send küldés küldése küldöm küld küldje elküldés elküldése elküldöm elküld beküldés beküldése beküldöm újraküldés újraküldése kiküldés kiküldése közzététel közzététele közzéteszem posztolás posztolása publikálás publikálása benyújtás benyújtása beadás beadása feladása felhívás felhívása visszahívás visszahívása újrahívás tárcsázás tárcsázása meghívása hívása küldd küldj elküldd elküldje beküld beküldje közzétesz tedd_közzé tegye_közzé posztolj hívd hívja hívom felhívom felhív hívd_meg hívja_meg meghívom
        send+call+noun hívás
        send meghívás
        del törlés törlése törlöm töröl törölje eltávolítás eltávolítása eltávolítom eltávolít kidobás kidobása eldobás eldobása megsemmisítés törlés_és_értesítés törlés_és_nincs_értesítés töröld törölj távolítsa_el távolítsd_el dobd_ki dobja_ki
        del+open elvetés elvetése elvetem elvet
        buy megvásárlás megvásárlása vásárlása megvásárolom megveszem megrendelem megrendelése rendelés_kötelezettséggel előrendelem előrendelése vedd_meg vegye_meg vásárolj vásároljon vásárol vásárolok rendeld_meg rendelje_meg megrendel rendelj rendeljen rendelek
        buy+paid vásárlás
        buy+order megrendelés előrendelés
        pay fizetése fizetek kifizetés kifizetése kifizetem befizetése adományozás adományozása adományozok licitálás licitálok átutalása átutalom fizet fizess fizessen kifizet befizet befizetem adományozz adományozzon adományoz
        pay+paid fizetés befizetés átutalás utalás pénzfelvétel
        out kijelentkezés kijelentkezem kijelentkeztetés kijelentkeztetése jelentkezz_ki jelentkezzen_ki
        off újraindítás újraindítása kikapcsolás kikapcsolása számítógép_leállítása rendszer_leállítása indítsa_újra indítsd_újra újraindít kapcsolja_ki kapcsold_ki
        book lefoglalás lefoglalása lefoglalom foglalok foglalj foglaljon foglald_le foglalja_le
        book+order foglalás
        share megosztás megosztása oszd_meg ossza_meg
        sub feliratkozás előfizetek kölcsönzés kölcsönzése bérlés bérlése meghosszabbítás meghosszabbítása hosszabbítás megújítás megújítása iratkozz_fel iratkozzon_fel fizess_elő fizessen_elő újítsa_meg újítsd_meg hosszabbítsa_meg
        sub+abo előfizetés
        fund hozzáadás hozzáadása felvétele igénylése kérése visszavonás visszavonása visszavonom visszavon támogatás támogatom adja_hozzá add_hozzá adj_hozzá
        fund+open feltöltés feltöltése
        empty ürítés ürítése kiürítés kiürítése ürítse_ki ürítsd_ki
        cancel lemondás lemondása lemondom visszavonás visszavonása sztornózás sztornózása sztornó felmondás felmondása mondd_le mondja_le lemond
        conf megerősítés megerősítése megerősítem véglegesítés véglegesítése véglegesítem leadás leadása leadom befejezés befejezése teljesítése erősítse_meg erősítsd_meg jóváhagyás jóváhagyása jóváhagyom adja_le add_le fejezze_be fejezd_be végrehajtása végrehajtás indítása elvégzése elvégzés
        start indítás indítása elindítás elindítása kezdés kezdése megkezdés megkezdése elkezdés elkezdése
        leave kilépés kilépek elhagyás elhagyása távozás lépj_ki lépjen_ki hagyd_el hagyja_el
        end bezárás bezárása lezárás lezárása megszüntetés megszüntetése deaktiválás deaktiválása inaktiválás inaktiválása inaktiválom zárja_be zárd_be szüntesse_meg
        put áthelyezés áthelyezése helyezés helyezése mozgatás mozgatása
        swap csere cseréje lecserélés lecserélése felülírás felülírása cserélje_le cseréld_le írja_felül írd_felül
        reset alaphelyzetbe_állítás alaphelyzetbe_állítása alaphelyzet formázása
        reset+open visszaállítás visszaállítása
        plan ütemezés ütemezése időzítés időzítése
        keep mentés mentése mentse megőrzés megőrzése megtartás megtartása
        open megnyitás megnyitása megjelenítés megjelenítése mutatás megtekintés megtekintése szerkesztés szerkesztése kezelés kezelése módosítása ellenőrzés ellenőrzése követés követése letöltés letöltése nyomtatás nyomtatása másolás másolása beillesztés beillesztése kivágás exportálás exportálása importálás importálása létrehozás létrehozása frissítés frissítése bejelentkezés belépés regisztráció regisztrálás megadása olvasás válaszadás továbbítás továbbítása elutasítás elutasítása összekapcsolás összehasonlítás összehasonlítása bekapcsolás bekapcsolása archiválás archiválása letiltás letiltása tiltás blokkolás blokkolása feloldás feloldása jelentése kipróbálás kipróbálom telepítés telepítése elfogadás elfogadása csatlakozás elrejtés elrejtése átnevezés átnevezése megkettőzés kiválasztás kiválasztása leállítás leállítása zárolása rögzítése vásárolj_tovább vásároljon_tovább
        open+light keresés* szűrés rendezés
        go tovább folytatás folytatása vissza ugrás
        allow engedélyezés engedélyezése engedélyezem jóváhagyás jóváhagyása ismételt_kérdés_mellőzése ne_kérdezze_újra folytatás_mindenképpen folytatás_mindenképp futtatás_mindenképp terv_jóváhagyása megbízom_benne beállítás_megbízhatóként
        allow+scope az_app_használata_közben app_használata_közben az_alkalmazás_használata_közben
        order rendelés* rendelés foglalása foglalásom
        paid tranzakció adomány borravaló tartozás licit
        visit időpont időpontot időpontfoglalás utazás járat repülőút találkozó vizsgálat
        abo előfizetése előfizetésem előfizetések tagság tagságom szerződés próbaidőszak
        account fiók fiókja fiókom fiókot profil profilom felhasználói_fiók
        trash kuka kukát kukába lomtár lomtárat lomtárba
        group csoport csoportot csoportból csatorna csatornából csatornáról szerver szerverről csapat csapatból közösség közösségből csevegés csevegésből beszélgetés beszélgetésből
        session munkamenet eszközről eszközökről eszközön eszközből rendszerből eszköz eszközök
        money pénz pénzt készpénz egyenleg egyenlegem összeg
        edits módosítás módosítások változtatások változások piszkozat piszkozatok vázlat vázlatok
        mac számítógép eszköz rendszer gép lemez memóriakártya merevlemez partíció meghajtó pendrive sd_kártya
        file fájl fájlok meglévő
        data előzmények adatok adat gyorsítótár sütik cookie napló csevegés beszélgetés tartalom lemez kötet tárhely legutóbbi
        factory beállítás beállítások
        factory+erasure gyári
        call videohívás hanghívás közvetítés élő_közvetítés élő_adás
        light szűrő szűrők szűrőt kijelölés* jelölés* formázás háttér szöveg zaj félkövér dőlt aláhúzás áthúzás behúzás animáció átmenet effekt oldaltörés csoportosítás értesítés értesítések árnyék szegély szín formátum stílus zászló jelölő csillag pipa kitűzés gombostű felirat feliratok kiemelés kedvelés menü automatikus_bejelentkezés megjelölés megjelölések
        light+aside kedvenc* oldalsáv* eszközsor* menüsor* dock*
        aside visszajelzés másolat hátra előre hátrébb előrébb diagnosztikai_adatok kód nekem magamnak
        feed hírlevél hírlevélről csatorna podcast
        tail mód módja lehetőségek beállításai előzményei gomb ikon
        not ne nem nincs soha mellőzése
        without nélkül
        without+keep mentés_nélkül mentése_nélkül
        and és
        or vagy
        now most azonnal azonnali rögtön fizetési_kötelezettséggel_járó fizetési_kötelezettséggel
        later később automatikusan
        again újra ismét újból újbóli
        fill+near a az
        with kártyával bankkártyával ezzel jel vel emailben részletekben részletre
        free ingyen ingyenes ingyenesen
        talk hogyan miért mi mit mikor ki hol nemrég legutóbb automatikus sikeres sikertelen sikerült befejeződött folyamatban kötelező
        fill összes összeset minden mindent mindenki mindenkinek mindenkinél mindenkitől mindenhol mindenhonnan innen onnan itt végleges véglegesen végérvényesen igen mindenképp mindenképpen csak ez ezt ennek ezek ezeket egy saját teljesen nálam nekem kijelölt kiválasztott privát_módon nyilvánosan ért havi évi
        scope mindig egyszer egyszeri minden_alkalommal teljes hozzáférés app alkalmazás használata használatakor közben hónap ezúttal kamera mikrofon fotók kontaktok névjegyek helyzet hely munkamenet automatikus nemrég legutóbb
        noun üzenet üzenetek üzenetet email emailek levél fotó fotók fénykép fényképek kép képek videó videók kamera mikrofon képernyő link hivatkozás lista oldal név jegyzet jegyzetek kontakt kontaktok névjegy hozzászólás megjegyzés kártya tárca elem elemek mappa könyvjelző ablak meghívó válasz jelentkezés űrlap hirdetés bejegyzés cím kosár kosárba teendő emlékeztető nemrég_törölt legutóbb_törölt
        noun+data jelszó jelszavak
        paid+request számla számlák ajánlat ajánlatot
        later+near előtt
        near keresztül segítségével
        near+fill ebbe ebben ebből erre erről ehhez erről
        erasure törlést eltávolítást
        talk+tail függőben
        request kérelem jelentkezés
        data+aside levélszemét levélszemetet spam spamet spamek
        tail+noun beállítása beállítását beállításának
        to neki vele ide
        """),
        // Romanian
        (.first, """
        send trimiteți trimite trimitere trimit retrimiteți retrimite expediați expediază transmiteți transmite publicați publică !postați postează sunați sună apelați apelează apelare reapelați reapelează !telefonați !invitați invită postare_pe postare_în postare_într_un postare_într_o
        send+fund depuneți depune
        del ștergeți șterge ștergere !eliminați elimină eliminare abandonați abandonează abandonare dezinstalați dezinstalează dezinstalare suprimați înlăturați înlătură confirmare_ștergere formatați_unitatea formatează_unitatea confirm_ștergerea îndepărtează
        buy cumpărați cumpără cumpăr cumpărare achiziționați achiziționează achiziționare comandați comand confirm_comanda confirm_plata precomandă precomandați
        pay plătiți plătește plătesc achitați achită !donați donează licitați licitează contribuiți contribuie reîncarcă_contul reîncărcați_contul
        out delogați delogare deconectați_vă deconectează_te deconectează_mă logout efectuați_logout
        off reporniți repornește repornire deconectare opriți_computerul oprește_computerul oprire_computer opriți_calculatorul oprește_calculatorul opriți_sistemul oprire_dispozitiv opriți_dispozitivul închideți_computerul închide_computerul închidere_computer oprire_sistem închide_calculatorul închideți_calculatorul
        book rezervați rezervă
        share partajați partajează partajare distribuiți distribuie
        sub abonați abonează abonare închiriați închiriază reînnoiți reînnoiește prelungiți prelungește
        fund adăugați adaugă adăugare retrageți retrage transferați transferă transferare solicitați solicită cereți cere virați susține susțineți
        empty goliți golește golire
        clear degajați degajează degajare curățați curăță
        cancel anulați anulează anulare infirmați infirmă renunțați renunță reziliați reziliază retrageți retrage
        conf confirmați confirmă finalizați finalizează finalizare completați completează plasați plasează efectuați efectuează încheiați depuneți depune efectuare aprobați aprobă autorizați autorizează
        start începeți începe porniți pornește lansați lansează inițiați începere inițiere inițiază
        leave părăsiți părăsește ieșiți ieși ieșire
        end închideți închide închidere încheie încheiere terminați dezactivați dezactivează
        put mutați mută puneți pune
        swap înlocuiți înlocuiește suprascrieți suprascrie
        reset resetați resetează resetare formatați formatează
        plan programați programează planificați planifică
        keep salvați salvează salvare păstrați păstrează salvarea păstrarea salva
        open deschideți deschide vizualizați vizualizează vezi vedeți afișați afișează arată editați editează modificați modifică gestionați gestionează schimbați schimbă selectați selectează alegeți alege căutați caută găsiți verificați verifică urmăriți urmărește descărcați descarcă încărcați încarcă imprimați tipăriți copiați copiază lipiți lipește decupați tăiați exportați exportă importați importă creați creează configurați configurează actualizați actualizează autentificați conectați conectează înregistrați înregistrează introduceți introdu citiți citește marcați marchează sortați sortează ordonați filtrați filtrează răspundeți răspunde redirecționați redirecționează respingeți respinge refuzați refuză asociați comparați compară activați activează arhivați arhivează blocați blochează deblocați deblochează raportați raportează încercați încearcă instalați instalează acceptați acceptă alăturați alătură participați redenumiți duplicați ascundeți ascunde mascați adormiți deselectați evidențiați opriți oprește refaceți reveniți
        go continuați continuă înapoi înainte mergeți mergi treci
        allow permiteți permite autorizați aprobați aprobă acordați acordați_încredere aveți_încredere nu_mai_primiți_această_întrebare nu_mai_întreba nu_mai_întrebați continuați_oricum rulați_oricum aprobați_planul
        order comanda comandă comenzi comenzii comenzile rezervarea rezervării rezervare precomanda precomenzi
        paid plata plată plății achiziția achiziție tranzacția tranzacție transferul transfer donația donație datoria bacșiș
        visit programarea programare vizita călătoria zborul cursa consultația întâlnirea
        abo abonament abonamentul abonamentului contract contractul perioada_de_probă încercare_gratuită încercarea_gratuită contractului
        account cont contul contului conturi conturile profil profilul
        trash coș coșul coșului
        group grup grupul grupului canal canalul server serverul echipa comunitatea chat chatul conversația conversație
        session sesiune sesiunea sesiunii sesiuni sesiunile dispozitive dispozitivele
        money bani banii fonduri sold soldul suma
        edits modificările modificări schimbările schimbări ciorna ciornă ciorne ciornele modificărilor
        mac computerul computer calculatorul calculator sistemul sistem dispozitivul dispozitiv discul cardul_de_memorie cardul_sd hard_diskul partiția stickul_usb
        file fișier fișierul fișiere fișierele existent existente
        data istoric istoricul istoricului date datele cookie cache conținut conținutul recente recent disc discul volum volumul jurnal jurnalul conversația memoria_tampon memoria_cache
        factory configurări configurările setări setările
        factory+erasure fabrică
        erasure ștergerea eliminarea anularea rezilierea retragerea dezinstalarea
        dispatch trimiterea trimiterii expedierea publicarea declarația
        call apel apelul apelului transmisiune transmisiunea
        light filtru filtrul filtre filtrele căutarea căutare căutările căutări selecția selecție selectarea formatarea formatare fundal fundalul fundalului text textul zgomot zgomotul aldin cursiv subliniere sublinierea tăierea indentarea animația animații animațiile tranziția efectul efecte efectele întreruperea sortarea gruparea notificarea notificări notificările umbra umbră bordura bordură culoarea culoare format stil stilul steag steagul steaua bifa acul fixarea aprecierea evidențierea evidențiere meniul marcajul autentificarea_automată
        light+aside favorite favoritele bara_laterală bara_de_instrumente bara_de_meniu
        aside comentarii feedback copie înapoi spate față date_de_diagnostic cod codul feedbackul mi
        feed newsletter newsletterul buletinul canalul podcast podcastul
        tail opțiuni opțiunile metode metodă metoda
        not nu niciodată
        without fără
        without+keep fără_salvare fără_a_salva
        and și
        or sau ori
        now acum imediat
        later mai_târziu ulterior ulterioară automat
        again din_nou iarăși
        to la pentru către în pe
        with cu prin folosind utilizând
        free gratuit gratis gratuită
        talk cum de_ce ce când cine unde doriți vrei vreți puteți recent automat ați
        fill tot toate toți tuturor acest această aceste acești acesta aceasta un o al a ai ale din de definitiv permanent oricum vă te mă îmi meu mea mele mei tău ta dvs da numai doar selectat selectate
        scope întotdeauna mereu o_dată accesul acces complet timpul utilizării aplicației aplicația lună notificări notificările camera cameră microfonul microfon locația localizarea localizare pozele fotografiile contactele
        noun mesaj mesajul mesaje mesajele e_mail email emailul invitație invitația poză poza poze pozele fotografie fotografia imagine imaginea video clipul videoclipul camera cameră microfonul ecranul ecran link linkul lista pagina numele nume notița notiță notițele contact contactul contacte comentariu comentariul card cardul articol articolul elementul cererea formularul anunțul adresa fereastra portofel răspuns răspunsul apelare_wi_fi apelare_wlan apelare_ppp apelare_de_pe gazde_și_invitați coșul_de_cumpărături coș_de_cumpărături coșului_de_cumpărături fotografii fotografiile
        noun+data parola parolă parole parolele
        paid+request factura factură facturi facturile ofertă oferta
        conf+again repetați repetă
        reset+open restaurați restaurează restabiliți
        talk+tail eșuat eșuată reușit reușită finalizată în_curs automată activată dezactivată întreruptă disponibilă încheiată începută interzisă neanulată programată nereușită nereușit
        later+near înainte_de
        request cererea candidatura
        send+noun comentați comentează
        data+aside spam spamul spamului mesaje_nedorite mesajele_nedorite
        tail+noun configurare configurarea configurării
        """),
        // Greek: mostly the deed as a noun, in front of what it is done to
        (.first, """
        send αποστολή στείλε στείλτε αποστείλετε στέλνω επαναποστολή υποβολή υποβάλετε υποβάλλω υπόβαλε δημοσίευση δημοσίευσε δημοσιεύστε ανάρτηση ανάρτησε αναρτήστε καλέστε κάλεσε τηλεφώνησε τηλεφωνήστε επανάκληση προσκαλέστε προσκάλεσε πρόσκληση αποστείλτε υποβάλτε
        send+call κλήση
        del διαγραφή διαγράψτε διάγραψε σβήσιμο σβήσε σβήστε αφαίρεση αφαιρέστε αφαίρεσε απεγκατάσταση κατάργηση_λογαριασμού απεγκαταστήστε απεγκατάστησε πετάξτε
        del+open κατάργηση καταργήστε κατάργησε
        buy αγοράστε αγόρασε αγοράζω παραγγείλετε παράγγειλε παραγγείλτε προπαραγγελία
        buy+paid αγορά
        pay πληρώστε πλήρωσε πληρώνω εξόφληση αποπληρωμή καταβολή δωρίστε κάντε_δωρεά ανανέωση_συνδρομής υποβολή_προσφοράς ανανέωση_υπολοίπου πληρωμή_λογαριασμού πληρωμή_λογαριασμών εξόφληση_λογαριασμού εξοφλήστε εξόφλησε δώρισε καταβάλετε
        pay+paid πληρωμή δωρεά ανάληψη κατάθεση
        out αποσυνδεθείτε αποσυνδέσου αποσύνδεση_από_το_icloud αποσύνδεση_από_το_store αποσύνδεση_από_το_app_store αποσύνδεση_χρήστη κάντε_αποσύνδεση κάνε_αποσύνδεση
        out+leave έξοδος
        off επανεκκίνηση επανέναρξη αποσύνδεση επανεκκίνηση_συσκευής απενεργοποίηση_υπολογιστή τερματισμός_λειτουργίας τερματισμός_λειτουργίας_υπολογιστή επανεκκινήστε επανεκκίνησε κάντε_επανεκκίνηση
        off+end τερματισμός
        book+order κράτηση
        book κλείστε κλείσε
        share κοινοποίηση κοινή_χρήση μοιράσου μοιραστείτε κοινοποιήστε κοινοποίησε
        sub ενοικίαση εγγραφή εγγραφείτε αναβάθμιση παράταση αναβαθμίστε αναβάθμισε ανανεώστε ανανέωσε εγγράψου ενοικιάστε
        sub+abo συνδρομή
        fund προσθήκη προσθέστε πρόσθεσε αίτηση ζητήστε υποστηρίξτε στηρίξτε ζήτησε
        fund+put μεταφορά μεταφέρετε
        empty άδειασμα αδειάστε άδειασε
        clear εκκαθάριση καθαρισμός απαλοιφή εκκαθαρίστε καθαρίστε καθάρισε
        cancel ακύρωση ακυρώστε ακύρωσε απόρριψη απορρίψτε καταγγελία λύση
        conf επιβεβαίωση επιβεβαιώστε επιβεβαίωσε επιβεβαιώνω ολοκλήρωση ολοκληρώστε ολοκλήρωσε καταχώριση καταχώρηση εκτέλεση κάντε οριστικοποίηση έγκριση εξουσιοδότηση εγκρίνετε εξουσιοδοτήστε καταχωρήστε πραγματοποίηση
        start έναρξη ξεκινήστε ξεκίνα εκκίνηση
        leave αποχώρηση αποχωρήστε εγκατάλειψη
        end κλείσιμο λήξη διακοπή απενεργοποίηση τερματίστε διακόψτε απενεργοποιήστε απενεργοποίησε
        put μετακίνηση
        swap αντικατάσταση αντικαταστήστε αντικατάστησε
        reset μηδενισμός μηδενίστε
        plan προγραμματισμός
        keep αποθήκευση αποθηκεύστε αποθηκευτεί αποθηκευτούν διατήρηση
        open αναίρεση άνοιγμα προβολή εμφάνιση επεξεργασία διαχείριση αλλαγή τροποποίηση επιλογή αναζήτηση εύρεση έλεγχος παρακολούθηση λήψη εκτύπωση αντιγραφή επικόλληση αποκοπή εξαγωγή εισαγωγή δημιουργία ρύθμιση ενημέρωση ανανέωση σύνδεση είσοδος ανάγνωση σήμανση ταξινόμηση φιλτράρισμα απάντηση προώθηση άρνηση σύγκριση ενεργοποίηση αρχειοθέτηση αποκλεισμός αναφορά δοκιμή εγκατάσταση αποδοχή συμμετοχή απόκρυψη μετονομασία αποεπιλογή ομαδοποίηση κλείδωμα επιστροφή ακολουθήστε δείτε δες στείλτε_μου στείλε_μου διαμόρφωση διαγραφή_από_το_newsletter διαγραφή_από_newsletter
        go συνέχεια συνεχίστε μετάβαση πίσω επόμενο επόμενη
        allow επιτραπεί επιτρέπεται επιτρέπονται επιτρέψτε έγκριση άδεια να_μη_γίνει_ξανά_ερώτηση συνέχεια_οπωσδήποτε συνέχιση_οπωσδήποτε εκτέλεση_οπωσδήποτε έγκριση_σχεδίου εμπιστοσύνη
        allow+scope κατά_τη_χρήση_της_εφαρμογής πλήρης_πρόσβαση
        order παραγγελία παραγγελίας παραγγελιών παραγγελίες κράτησης κρατήσεων
        paid αγοράς αγορών πληρωμής πληρωμών συναλλαγή συναλλαγής δωρεάς φιλοδώρημα οφειλής οφειλή
        visit ραντεβού ταξίδι ταξιδιού πτήση πτήσης διαδρομή διαδρομής επίσκεψη επίσκεψης συνάντηση συνάντησης κούρσα κούρσας
        abo συνδρομής συνδρομών συμβόλαιο συμβολαίου δοκιμαστική_περίοδο δοκιμαστικής_περιόδου δωρεάν_δοκιμή δωρεάν_δοκιμής σύμβαση σύμβασης σύμβασή
        account λογαριασμός λογαριασμού λογαριασμό λογαριασμοί λογαριασμών προφίλ
        trash κάδος κάδου κάδο
        trash+to στον_κάδο
        group ομάδα ομάδας κανάλι καναλιού διακομιστή κοινότητα κοινότητας συνομιλία συνομιλίας συζήτηση συζήτησης
        session συνεδρία συνεδρίας συνεδριών συσκευές συσκευών σύστημα
        money χρήματα χρημάτων υπόλοιπο υπολοίπου ποσό ποσού
        edits αλλαγές αλλαγών τροποποιήσεις τροποποιήσεων πρόχειρο πρόχειρου προσχέδιο προσχεδίου
        mac υπολογιστής υπολογιστή συστήματος κάρτας_μνήμης κάρτα_μνήμης δίσκου δίσκο δίσκος σκληρού_δίσκου διαμερίσματος
        file αρχείο αρχείου αρχεία αρχείων υπάρχον
        data ιστορικό ιστορικού δεδομένα δεδομένων μνήμη μνήμης cookies περιεχόμενο περιεχομένου δίσκος δίσκου τόμου πρόσφατων συνομιλίας συζήτησης αρχείο_καταγραφής cache κρυφή_μνήμη κρυφής_μνήμης
        factory ρυθμίσεις ρυθμίσεων τρόπου_πληρωμής τρόπος_πληρωμής τρόπο_πληρωμής μεθόδου_πληρωμής μέθοδος_πληρωμής
        factory+erasure εργοστασιακές εργοστασιακών
        erasure διαγραφής αφαίρεσης ακύρωσης υπαναχώρησης υπαναχώρηση
        dispatch αποστολής υποβολής δημοσίευσης
        call κλήσης βιντεοκλήση βιντεοκλήσης ζωντανή_μετάδοση μετάδοση μετάδοσης
        light φίλτρ* αναζήτησης αναζητήσεων επιλογής επιλογών μορφοποίηση μορφοποίησης φόντο φόντου κείμενο κειμένου θορύβου έντονα πλάγια υπογράμμιση υπογράμμισης διακριτής εσοχή εσοχής κίνηση κίνησης εφέ μετάβασης αλλαγής ταξινόμησης ομαδοποίησης γνωστοποίηση γνωστοποίησης γνωστοποιήσεις γνωστοποιήσεων ειδοποίηση ειδοποιήσεις ειδοποιήσεων σκιά σκιάς περίγραμμα περιγράμματος χρώμα χρώματος μορφή στιλ σημαία σημαίας αστέρι πινέζας υπότιτλων επισήμανση επισήμανσης μενού αποκλεισμού σίγασης καρφιτσώματος μου_αρέσει αυτόματης_σύνδεσης φως φωτός φώτα φώτων λάμπα λάμπας
        light+aside αγαπημέν* πλαϊνή_στήλη γραμμή_εργαλείων γραμμή_μενού dock
        aside σχολίων σχόλια αντιγράφου αντίγραφο φόντο βάθος πίσω εμπρός διαγνωστικών κωδικού κωδικός
        feed newsletter ενημερωτικό_δελτίο podcast
        tail τρόπος τρόποι
        not μη μην όχι δεν ποτέ
        without χωρίς
        without+keep χωρίς_αποθήκευση
        and και
        or !ή
        now τώρα άμεσα άμεση αμέσως με_υποχρέωση_πληρωμής
        later αργότερα μετά αυτόματα
        again ξανά πάλι εκ_νέου
        to σε στο στη στην στον στα στις στους προς για
        near από κατά
        with με μέσω
        free δωρεάν
        talk πώς γιατί τι πότε ποιος πού θέλετε μπορείτε πρόσφατα πρόσφατες
        talk+tail αυτόματη απέτυχε ολοκληρώθηκε σε_εξέλιξη σε_αναμονή σε_εκκρεμότητα επιτυχής ανεπιτυχής απαιτείται έληξε μη_διαθέσιμη μη_διαθέσιμο μη_διαθέσιμος
        fill+talk η ο οι το τα
        fill όλων όλα όλες όλους όλοι όλη τις τον την τη της των του τους ένα μια ενός μιας αυτό αυτή αυτού αυτής αυτών να γίνει οριστικά οριστική μόνιμα μόνιμη πάντως οπωσδήποτε ούτως_ή_άλλως για_πάντα ναι μόνο επίσης μου σας σου επιλεγμένων επιλεγμένα
        scope πάντα μία_φορά μια_φορά πρόσβαση πλήρης χρήση εφαρμογή εφαρμογής μήνα κάμερα κάμερας μικρόφωνο μικροφώνου τοποθεσία τοποθεσίας φωτογραφίες φωτογραφιών επαφές επαφών αυτή_τη_φορά
        noun μήνυμα μηνύματος μηνύματα μηνυμάτων email φωτογραφία φωτογραφίας φωτογραφιών εικόνα εικόνας βίντεο κάμερας οθόνη οθόνης σύνδεσμος συνδέσμου λίστα λίστας σελίδα σελίδας όνομα σημείωση σημείωσης σημειώσεων επαφή επαφής επαφών σχόλιο σχολίου κάρτα κάρτας στοιχείο στοιχείου στοιχείων αγγελία αγγελίας φόρμα φόρμας παράθυρο παραθύρου πρόσκλησης δωρεάν_αποστολή απάντησης φακέλου καλάθι καλαθιού πληρωμή_και_αποστολή αποστολή_και_πληρωμή πορτοφόλι πορτοφολιού
        reset+open επαναφορά ανάκτηση
        start+open ενεργοποίησε
        noun+data συνθηματικό συνθηματικού κωδικός κωδικού κωδικών
        paid+request τιμολόγιο τιμολογίου λογαριασμό_πληρωμής προσφορά προσφοράς
        later+near πριν
        not+keep να_μη_διατηρηθεί να_μην_διατηρηθεί
        request αίτηση αίτησης
        cancel+fund απόσυρση απόσυρσης
        send+noun σχολίασε
        data+aside ανεπιθύμητα ανεπιθύμητων ανεπιθύμητη_αλληλογραφία ανεπιθύμητης_αλληλογραφίας spam
        """),
        // Hebrew: the deed as a noun (“מחיקת החשבון”), an order (“מחק”) or an infinitive. The letters that are written together with the next word are taken off by `readings`.
        (.first, """
        send שליחה שליחת שלח שלחי שלחו לשלוח הגשה הגשת הגש הגישו להגיש פרסום פרסם פרסמו לפרסם התקשר התקשרי התקשרו התקשרות להתקשר חיוג חייג חייגו לחייג שגר שליחת_הזמנה שליחת_ההזמנה שליחת_הזמנות הזמנת_חברים הזמנת_אנשים הזמנת_חבר הזמנת_אחרים הזמנת_שחקן הזמנת_שחקנים הזמנת_משתתפים הזמנה_באמצעות הזמנה_דרך הזמנה_להצטרף הזמנת_המשפחה הזמנת_משפחה הזמנת_איש_קשר הזמנת_אורחים הזמנת_משתמשים הגישי שגרו לשגר
        send+call שיחת_וידאו שיחה_קולית שיחת_טלפון
        del מחיקה מחיקת מחק מחקי מחקו למחוק הסרה הסרת הסר הסירו להסיר השלכה השלך הסרת_מועמדות משיכת_מועמדות ביטול_מועמדות הסירי השליכו להשליך
        buy רכוש רכשו לרכוש קנה קני קנו לקנות הזמינו_מראש הזמן_מראש הזמיני_מראש רכשי הזמנה_מראש
        buy+shy הזמן הזמיני הזמינו להזמין
        buy+paid רכישה רכישת קנייה קניה קניית
        pay לשלם שלם שלמי שלמו תרום תרמו לתרום הרשמה_למינוי
        pay+paid תשלום תרומה משיכה משיכת הפקדה הפקדת
        out התנתקות התנתק התנתקי התנתקו להתנתק ניתוק_משתמש ניתוק_המשתמש
        out+leave יציאה
        off הפעלה_מחדש הפעל_מחדש הפעלת_המחשב_מחדש אתחול אתחל כיבוי כבה לכבות הפעילו_מחדש אתחלו לאתחל
        book שריין
        share שיתוף שתף שתפו לשתף שתפי
        sub השכרה לשכור חידוש חדש שדרוג שדרג לשדרג שדרגו רישום
        fund הוספה הוספת הוסף הוסיפו להוסיף בקשת טעינת טעינה תמכו תמיכה
        fund+put העברה העברת העבר להעביר
        empty ריקון רוקן לרוקן רוקנו
        clear ניקוי נקה לנקות נקו
        cancel ביטול בטל בטלו לבטל בטלי
        conf ביצוע בצע לבצע השלמה השלמת השלם השלימו להשלים בצעו בצעי השלימי
        conf+end סיום סיים לסיים
        start התחלה התחלת התחל התחילו להתחיל
        leave עזיבה עזיבת עזוב לעזוב עזבו עזבי
        end סגירה סגירת סגור לסגור השבתה השבתת השבת סגרו סגרי סיימו
        put הזזה הזז
        swap החלפה החלפת החלף להחליף החליפו
        reset איפוס אפס לאפס אפסו
        plan תזמון תזמן
        keep שמירה שמירת שמור שמרי שמרו לשמור תשמור השארה השארת השאר להשאיר השאירו
        open פתיחה פתיחת פתח עריכה עריכת ערוך הצגה הצגת הצג ניהול נהל שינוי שנה בחר בחרו חפש חפשו בדיקה בדוק מעקב עקוב הורדה הורדת הורד הדפסה הדפס העתקה העתקת העתק הדבקה הדבק גזירה ייצוא ייבוא יצירה יצירת צור הגדרה הגדר עדכון עדכן התחברות התחבר התחברי להתחבר קריאה סמן סינון תשובה השב הגב דחייה דחה סירוב סרב השוואה הפעלה הפעלת הפעל ארכוב חסום דיווח דווח התקנה התקן קבלה קבל הצטרפות הצטרף הסתרה הסתרת הסתר שכפול הרדם נעילה נעילת נעל הרשמה הירשם הירשמו להירשם החזרה הגדרת טעינה_מחדש
        open+light חיפוש בחירה בחירת מיון חסימה חסימת
        go המשך המשיכו להמשיך מעבר עבור עברו חזרה הבא הקודם
        allow אפשר לאפשר הרשאה מתן אמון לא_לשאול_שוב המשך_בכל_זאת הפעלה_בכל_זאת אישור_התוכנית
        allow+conf אישור אשר לאשר אשרו אשרי
        allow+scope פעם_אחת אישור_קבוע הרשאה_קבועה בעת_השימוש_ביישום גישה_מלאה
        order הזמנה הזמנת הזמנות הזמנה_מוקדמת הזמנה_מראש
        paid עסקה עסקת חוב העברה_בנקאית העברות_בנקאיות
        visit תור תורים פגישה פגישת נסיעה טיסה טיול ביקור
        abo מינוי מנוי מינויים מנויים חוזה תקופת_ניסיון חברות
        account חשבון חשבונות פרופיל
        trash פח אשפה
        group+data+call שיחה
        group+data צאט התכתבות
        group קבוצה קבוצת ערוץ שרת קהילה צוות
        session מכשירים התקנים
        money כסף יתרה סכום יתרת כספים
        edits שינויים טיוטה טיוטת טיוטות
        mac מחשב מערכת מכשיר כרטיס_הזיכרון כרטיס_זיכרון דיסק כונן מחיצה
        file קובץ קבצים קיים קיימים קיימת
        data היסטוריה היסטוריית נתונים נתוני מטמון עוגיות אחרונים אחרונות יומן תוכן כונן
        factory הגדרות
        factory+erasure יצרן
        call שידור שידור_חי שיחת
        light מסנן מסננים פילטר פילטרים חיפושים עיצוב רקע מלל טקסט רעש עבה נטוי קו_תחתון קו_חוצה הזחה הנפשה אנימציה אפקט אפקטים קיבוץ צל גבול צבע פורמט סגנון דגל סימון כוכב נעץ סיכה לב כתוביות הצמדה הצמדת הדגשה הדגשת סימניה תפריט לייק השתקה השתקת עדכונים התראות התראה
        light+aside מועדפים סרגל_צד סרגל_הצד סרגל_כלים סרגל_הכלים מסרגל_הכלים מסרגל_הצד שורת_התפריטים משורת_התפריטים
        aside משוב עותק אחורה אחור קדימה קוד לי
        feed ניוזלטר עלון פודקאסט רשת הרשת שרת השרת לקוח הלקוח
        tail אמצעי שיטות אפשרויות
        not לא אל אין לעולם
        without ללא בלי
        without+keep ללא_שמירה בלי_לשמור מבלי_לשמור
        or או
        now עכשיו כעת מיידית מיידי מיד כרגע
        later מאוחר_יותר אוטומטית מתוזמנת נכשלה נכשל הושהתה הושהה אוטומטי
        again שוב מחדש חוזרת נוספת
        near מתוך מן
        with עם באמצעות בכרטיס_אשראי באשראי בתשלומים
        free חינם בחינם ללא_תשלום
        talk איך למה מה מתי מי איפה האם רוצה לאחרונה
        talk+tail נכשלה נכשל הושלמה הושלם מתבצעת מתבצע ממתין ממתינה
        fill הכול הכל כל כולם כולן את של זה זו זאת אלה שלי שלך שלנו צמיתות לצמיתות תמיד סופית בכל_זאת כן רק גם אצל י ה ת יום_שלם ליום_שלם מלא מלאה
        scope תמיד קבוע גישה מלאה שימוש יישום אפליקציה חודש הפעם מצלמה מיקרופון מיקום תמונות
        noun קנה_מידה הודעה הודעת הודעות דואל אימייל מייל תמונה תמונת תמונות סרטון סרטונים וידאו מצלמה מסך קישור רשימה רשימת עמוד שם פתק פתקים הערה הערת הערות תגובה תגובת תגובות איש_קשר אנשי_קשר כרטיס כרטיסים ארנק פריט פריטים תיקיה תיקייה מודעה מודעת טופס בקשה חלון דואר אלבום אירוע תזכורת סל עגלה חיוג_אוטומטי מצב_טיסה
        noun+data סיסמה סיסמאות ססמה
        paid+request חשבונית חשבוניות הצעת_מחיר
        reset+open שחזור
        later+near לפני
        request מועמדות בקשה
        cancel+fund משיכת_מועמדות הסרת_מועמדות
        and ו
        data+aside ספאם דואר_זבל זבל
        """),
        // Hindi: the deed at the end, mostly a thing with “करें” (do) behind it
        (.tight, """
        send भेजें भेजो भेजिए भेज कॉल_करें कॉल_करो फोन_करें डायल_करें पोस्ट_करें पोस्ट_करो सबमिट सबमिट_करें सब्मिट_करें लाइव_जाएं प्रकाशित_करें पब्लिश_करें ट्वीट_करें रीट्वीट_करें रीपोस्ट_करें आमंत्रित_करें इनवाइट_करें कमेंट_करें दाखिल_करें रेटिंग_दर्ज_करें समीक्षा_दर्ज_करें ईमेल_करें मेल_करें airdrop_करें
        send+fund जमा_करें
        del डिलीट डिलीट_करें डिलीट_करो हटाएं हटायें हटाओ हटा मिटाएं मिटायें मिटाओ मिटा अनइंस्टॉल अनइंस्टॉल_करें नष्ट_करें ट्रैश_करें बदलाव_छोड़ें परिवर्तन_छोड़ें
        buy खरीदें खरीदो खरीदिए खरीद_लें ऑर्डर_करें ऑर्डर_दें ऑर्डर_प्लेस_करें प्री_ऑर्डर_करें प्रीऑर्डर_करें
        pay भुगतान_करें भुगतान_करो पेमेंट_करें पे_करें चुकाएं दान_करें दान_दें डोनेट_करें टॉप_अप_करें रिचार्ज_करें बोली_लगाएं बोली_लगाएँ
        out लॉग_आउट लॉगआउट साइन_आउट लॉग_ऑफ
        off रीस्टार्ट शटडाउन शट_डाउन रीबूट पुनरारंभ_करें कंप्यूटर_बंद_करें mac_बंद_करें
        book बुक_करें आरक्षित_करें बुकिंग_करें
        share शेयर_करें साझा_करें
        sub सब्सक्राइब_करें सदस्यता_लें अपग्रेड_करें किराए_पर_लें नवीनीकृत_करें रिन्यू_करें
        fund जोड़ें अनुरोध_करें
        fund+leave निकालें
        fund+put ट्रांसफर_करें
        empty खाली_करें
        clear साफ_करें क्लियर_करें क्लीयर_करें
        cancel रद्द_करें कैंसिल_करें कैंसल_करें निरस्त_करें खारिज_करें त्यागें
        conf पुष्टि_करें कन्फर्म_करें पूरा_करें पूरी_करें प्लेस_करें सत्यापित_करें स्वीकृत_करें मंजूर_करें
        start शुरू_करें प्रारंभ_करें आरंभ_करें
        leave छोड़ें छोड़_दें निकलें बाहर_निकलें
        end बंद_करें समाप्त_करें खत्म_करें रोकें रुकें निष्क्रिय_करें अक्षम_करें डिएक्टिवेट_करें बंद
        put मूव_करें ले_जाएं डालें भेज_दें
        swap ओवरराइट_करें प्रतिस्थापित_करें अधिलेखित_करें मौजूदा_फाइलें_बदलें मौजूदा_फाइल_बदलें फाइल_बदलें फाइलें_बदलें
        reset रीसेट रीसेट_करें फॉर्मेट_करें
        plan शेड्यूल_करें
        keep सहेजें सेव_करें रखें
        open खोलें संपादित_करें एडिट_करें कॉपी_करें पेस्ट_करें कट_करें डाउनलोड_करें इंस्टॉल_करें अपडेट_करें प्रिंट_करें खोजें सर्च_करें फिल्टर_करें साइन_इन_करें लॉग_इन_करें लॉगिन_करें साइन_अप_करें रजिस्टर_करें स्वीकार_करें अस्वीकार_करें शामिल_हों जुड़ें जॉइन_करें एक्सपोर्ट_करें इंपोर्ट_करें छिपाएं दिखाएं देखें चुनें चुने चालू_करें सक्षम_करें ट्रैक_करें ब्लॉक_करें अनब्लॉक_करें आर्काइव_करें बनाएं बदलें पहले_जैसा_करें पूर्ववत_करें रिवर्ट_करें लॉक_करें स्लीप_करें जवाब_दें उत्तर_दें फॉरवर्ड_करें रिपोर्ट_करें भरोसा_करें फॉलो_करें अनफॉलो_करें म्यूट_करें पिन_करें लाइक_करें पढ़ें सेट_करें प्रबंधित_करें मैनेज_करें जांचें लागू_करें दर्ज_करें हाइलाइट_करें लें पाएं डाउनलोड इंस्टॉल अपडेट आर्काइव सेटअप_करें
        reset+open रीस्टोर_करें पुनर्स्थापित_करें
        go जारी_रखें आगे_बढ़ें जाएं आगे अगला अगले वापस पीछे
        allow अनुमति_दें भरोसा_करें दोबारा_न_पूछें फिर_से_न_पूछें फिर_भी_जारी_रखें फिर_भी_चलाएँ योजना_को_मंज़ूरी_दें
        allow+conf अनुमोदित_करें मंजूरी_दें
        order ऑर्डर आदेश बुकिंग
        paid भुगतान पेमेंट खरीदारी खरीद लेनदेन बिल दान टिप ट्रांसफर बैंक_ट्रांसफर
        visit अपॉइंटमेंट यात्रा उड़ान फ्लाइट मीटिंग राइड आरक्षण
        abo सब्सक्रिप्शन सदस्यता अनुबंध ट्रायल मुफ्त_ट्रायल
        account खाता खाते अकाउंट प्रोफाइल
        trash रद्दी ट्रैश कूड़ेदान कचरा कचरे रीसाइकल_बिन रीसायकल_बिन बिन
        group समूह ग्रुप चैनल सर्वर कम्यूनिटी समुदाय टीम
        group+data चैट वार्तालाप बातचीत
        session डिवाइस डिवाइसों सत्र सेशन
        money पैसे पैसा पैसों राशि रकम बैलेंस शेष_राशि धन
        edits बदलाव बदलावों परिवर्तन परिवर्तनों ड्राफ्ट
        mac कंप्यूटर सिस्टम मेमोरी_कार्ड डिस्क हार्ड_डिस्क ड्राइव पार्टीशन एसडी_कार्ड
        file फाइल फाइलें फाइलों मौजूदा
        data हिस्ट्री इतिहास डेटा कैश कुकीज कुकी हालिया_आइटम डिस्क लॉग सभी_हालिया
        factory सेटिंग सेटिंग्स सेटिंग्ज सेटिंग्ज़
        factory+erasure फैक्ट्री फैक्टरी
        erasure डिलीशन निरस्तीकरण
        dispatch प्रेषण सबमिशन
        call+noun कॉल
        call वीडियो_कॉल ऑडियो_कॉल वॉइस_कॉल प्रसारण लाइव_प्रसारण लाइव_स्ट्रीम
        light फिल्टर फिल्टरों हाइलाइट बैकग्राउंड टेक्स्ट बोल्ड इटैलिक रेखांकन अंडरलाइन स्ट्राइकथ्रू शैली स्टाइल रंग कलर छाया शैडो बॉर्डर चयन खोज खोजों बुकमार्क सबटाइटल म्यूट लाइक पसंद सूचना सूचनाएं नोटिफिकेशन ऐनिमेशन एनिमेशन प्रभाव इफेक्ट पिन फॉर्मेटिंग फ्लैग तारा शोर मेन्यू
        light+aside पसंदीदा साइडबार टूलबार डॉक मेन्यू_बार मेनू_बार
        aside फीडबैक प्रतिक्रिया कॉपी पीछे आगे कोड मुझे
        feed न्यूजलेटर पॉडकास्ट
        tail तरीके तरीका विधि विधियां विकल्प गए गया गई हुआ हुई हुए है हैं था रहा रही रहे
        not न नहीं मत ना
        not+keep न_सहेजें नहीं_सहेजें सेव_न_करें न_सेव_करें मत_सहेजें सेव_नहीं_करें
        without बिना
        without+keep बिना_सहेजे सहेजे_बिना बिना_सेव_किए सेव_किए_बिना
        and और एवं करके
        or या
        now अभी तुरंत
        later बाद_में ऑटोमैटिकली ऑटोमैटिक अपने_आप स्वचालित_रूप_से
        again फिर_से दोबारा पुनः वापस
        to को में पर के_लिए
        near से का के की दौरान तक
        with के_साथ द्वारा
        free मुफ्त फ्री निःशुल्क
        talk क्यों कैसे कब कौन कहां हालिया हाल_ही_में
        talk+tail किए किया की_गई की_गईं विफल असफल सफल पूर्ण_हुआ
        fill सभी सब इस इसे इन इन्हें यह वह ये वे मेरा मेरे मेरी अपना अपने अपनी आपका आपके आपकी सारे सारी सारा स्थायी_रूप_से हमेशा_के_लिए फिर_भी हां करें करना करो कीजिए कर दें दो दीजिए लें ही भी केवल सिर्फ चयनित चुने_हुए चुनी_हुई सबसे क्या पूरी_तरह
        scope एक_बार हमेशा पूर्ण ऐक्सेस एक्सेस पहुंच ऐप उपयोग इस्तेमाल उपयोग_करते_समय इस_बार महीना कैमरा माइक्रोफोन स्थान तस्वीरें
        noun संदेश संदेशों मैसेज ईमेल मेल तस्वीर तस्वीरें तस्वीरों फोटो वीडियो लिंक सूची लिस्ट पृष्ठ पेज नाम नोट नोट्स संपर्क कार्ड आइटम फोल्डर दस्तावेज ऐप ऐप्स टैब विंडो कार्ट स्क्रीन पता इवेंट रिमाइंडर एल्बम फॉर्म आमंत्रण टिप्पणी कमेंट पोस्ट विज्ञापन वॉलेट
        noun+data पासवर्ड पासकोड
        paid+request इनवॉइस चालान
        request आवेदन
        cancel+fund वापस_लें
        send+noun टिप्पणी_करें
        data+aside स्पैम जंक जंक_मेल
        tail+noun सेटअप
        """),
    ]

    // MARK: looking a word up

    /// `raw`: with its accents. “Pågår” is not the Spanish “pagar”, but “REGLER” is “régler” (`strict`: not even that).
    private struct Entry { let lang: Int, roles: UInt64, raw: String, strict: Bool }
    private struct Book {
        var words: [String: [Entry]] = [:]              // “in den papierkorb” is one of them
        var starts: Set<String> = []                    // the first words of those that are more than one
        var apart: [String: [(String, Entry)]] = [:]    // “zet … uit”
        var stems: [Character: [(String, Entry)]] = [:], ends: [Character: [(String, Entry)]] = [:]     // by the first letter, by the last
        var longest: [Character: Int] = [:]             // scripts without spaces: how long a word that begins with this sign can be
    }
    /// What a deed is as a thing: “the payment”, “the deletion”.
    private static func thing(_ deed: UInt64) -> UInt64 { deed & ~verbs | (deed & bits(.buy, .pay) != 0 ? W.paid.bit : deed & W.del.bit != 0 ? W.erasure.bit : deed & W.send.bit != 0 ? W.dispatch.bit : deed & ~verbs == 0 ? W.noun.bit : 0) }
    private static let book: Book = {
        var b = Book()
        let bits = Dictionary(uniqueKeysWithValues: W.allCases.map { ("\($0)", $0.bit) })
        for (lang, (_, text)) in lexicon.enumerated() {
            for line in text.split(separator: "\n") {
                let l = line.split(separator: " "); var roles: UInt64 = 0
                for r in l.first?.split(separator: "+") ?? [] { roles |= bits[String(r)] ?? 0; assert(bits[String(r)] != nil, "no such role: \(r)") }
                for w in zip(l, plain(String(line)).lowercased().split(separator: " ")).dropFirst() {
                    var key = w.1; let exact = key.first == "!", here = key.first == "@"; if exact || here { key = key.dropFirst() }
                    if here, !home.contains(lang) { continue }
                    let e = Entry(lang: lang, roles: roles, raw: written(String(exact || here ? w.0.dropFirst() : w.0)), strict: exact)
                    if key.first == "*", let c = key.last { b.ends[c, default: []].append((String(key.dropFirst()), e)); continue }
                    if key.last == "*", let c = key.first { b.stems[c, default: []].append((String(key.dropLast()), e)); continue }
                    if let i = key.firstIndex(of: "…") { b.apart[String(key[..<i]), default: []].append((String(key[key.index(after: i)...]), e)); continue }
                    let parts = key.split(separator: "_").map { bare(String($0)) }, name = parts.joined(separator: " ")
                    if parts.count > 1 { b.starts.insert(parts[0]) }
                    var known = b.words[name] ?? []
                    if let i = known.firstIndex(where: { $0.lang == lang && $0.raw == e.raw && $0.strict == exact }) { known[i] = Entry(lang: lang, roles: (roles | known[i].roles) & ~(here ? W.shy.bit : 0), raw: e.raw, strict: exact) } else { known.append(e) }
                    b.words[name] = known
                    if let c = name.first, sign(c) { b.longest[c] = max(b.longest[c] ?? 0, name.count + 1) }
                }
            }
        }
        // “删除的照片”: the photos that were deleted; “我的购买”: what I bought, “我的订阅”: the subscription
        for (name, known) in b.words {
            guard let e = known.first(where: { $0.lang == chinese && $0.roles & verbs != 0 }) else { continue }
            if b.words[name + "的"] == nil { b.words[name + "的"] = [Entry(lang: chinese, roles: W.noun.bit, raw: e.raw + "的", strict: false)] }
            if b.words["的" + name] == nil { b.words["的" + name] = [Entry(lang: chinese, roles: thing(e.roles), raw: "的" + e.raw, strict: false)]; b.longest["的"] = max(b.longest["的"] ?? 0, name.count + 1) }
        }
        return b
    }()

    // MARK: cutting a name into words

    private enum Piece { case mark(Bool), word(String, raw: String, capital: Bool), signs([Character]), number, price, and, or, name }
    /// In small letters, with accents. Turkish capitals lose or gain a dot on the way, so there is only one kind of i; Romanian is written with two kinds of ș and ț.
    private static func written(_ s: String) -> String {
        let t = s.lowercased()
        guard t.unicodeScalars.contains(where: { let v = $0.value; return v == 0x131 || v == 0x15F || v == 0x163 || v == 0x307 || v == 0x327 }) else { return t }
        return t.replacingOccurrences(of: "i\u{307}", with: "i").replacingOccurrences(of: "ı", with: "i").replacingOccurrences(of: "ş", with: "ș").replacingOccurrences(of: "ţ", with: "ț")
    }
    /// Without accents and wide signs; Arabic and Hebrew without their vowels, and with one kind of alef; Greek with one kind of s; Hindi without the dot
    /// that only some write (ख़, ख).
    private static func plain(_ s: String) -> String {
        let t = s.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
        guard t.unicodeScalars.contains(where: { let v = $0.value; return v == 0xDF || v == 0x131 || v == 0x3C2 || v >= 0x5B0 && v < 0x5C8 || v >= 0x600 && v < 0x700 || v >= 0x900 && v < 0x980 }) else { return t }
        return String(String.UnicodeScalarView(t.unicodeScalars.flatMap { c -> [Unicode.Scalar] in
            switch c.value { case 0xDF: return ["s", "s"]; case 0x131: return ["i"]; case 0x3C2: return ["\u{3C3}"]; case 0x622, 0x623, 0x625: return ["\u{627}"]; case 0x640, 0x64B...0x65F, 0x670, 0x5B0...0x5C7, 0x93C: return []
            case 0x901: return ["\u{902}"]; case 0x958...0x95F: return [["\u{915}", "\u{916}", "\u{917}", "\u{91C}", "\u{921}", "\u{922}", "\u{92B}", "\u{92F}"][Int(c.value - 0x958)]]; default: return [c] }
        }))
    }
    /// An Arabic word without its article, also behind a preposition that is written together with it.
    private static func bare(_ w: String) -> String {
        guard let v = w.unicodeScalars.first?.value, v >= 0x620, v < 0x700, w.count > 4 else { return w }
        return w.hasPrefix("ال") || w.hasPrefix("لل") ? String(w.dropFirst(2)) : w.hasPrefix("بال") ? String(w.dropFirst(3)) : w
    }
    private static func sign(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value, v >= 0x3005 else { return false }
        return v == 0x3005 || v >= 0x3040 && v < 0xA000 && v != 0x30FB || v >= 0xAC00 && v < 0xD7B0
    }
    /// Do, for a friend and for a stranger: the lists have only “करें”.
    private static let hindi = ["करो": "करें", "कीजिए": "करें", "कीजिये": "करें", "करिए": "करें", "करिये": "करें", "दीजिए": "दें", "दीजिये": "दें", "लीजिए": "लें", "लीजिये": "लें"]
    private static let closers: [Character: String] = ["„": "“”", "“": "”“", "”": "”", "«": "»", "»": "«»", "‹": "›", "「": "」", "『": "』", "《": "》", "\"": "\"", "‚": "‘’"]
    private static let money: Set<String> = ["eur", "euro", "euros", "usd", "chf", "gbp", "cad", "aud", "kr", "sek", "nok", "dkk", "zl", "zł", "pln", "tl", "try", "руб", "р", "₽", "rub", "円", "元", "원", "jpy", "krw", "cny", "rmb", "r", "brl", "грн", "uah", "kc", "czk", "ft", "huf", "lei", "leu", "ron", "ils", "inr", "ر", "درهم", "ريال"]
    /// Accents, invisible marks, and what stands in brackets (a shortcut, a count) are left out; what stands in quotes is somebody’s name for
    /// something. Nil: it ends in “…”, so it only opens the next dialog, or in a colon, so it is a heading.
    /// “Очистить «Корзину»”, 「ゴミ箱」を空にする: in quotes as well the Bin is the Bin (and the folder for spam that one), not a name that somebody gave.
    private static func folder(_ name: String) -> [Piece]? {
        guard name.count < 40, let p = cut(name) else { return nil }
        let key = p.map { p -> String in switch p { case .word(let w, _, _): return bare(w); case .signs(let r): return String(r.filter { $0 != " " }); default: return "?" } }.joined(separator: " ")
        return book.words[key]?.contains { $0.roles & W.trash.bit != 0 || $0.roles & bits(.data, .aside) == bits(.data, .aside) } ?? false ? p : nil
    }
    private static func cut(_ label: String, inside: Bool = false) -> [Piece]? {
        let hidden: (Unicode.Scalar) -> Bool = { let v = $0.value; return v == 0xAD || v == 0x61C || v >= 0x200B && v <= 0x200F || v >= 0x202A && v <= 0x202E || v >= 0x2060 && v <= 0x206F || v >= 0xFE00 && v <= 0xFE0F || v == 0xFEFF }
        var text = label.unicodeScalars.contains { $0.value >= 0xFF00 && $0.value < 0xFFF0 } ? label.folding(options: .widthInsensitive, locale: nil) : label
        if text.unicodeScalars.contains(where: hidden) { text = String(String.UnicodeScalarView(text.unicodeScalars.filter { !hidden($0) })) }
        let s = Array(text); var out: [Piece] = [], word = "", depth = 0, i = 0, dots = 0, run: [Character] = []
        func close() {
            if !run.isEmpty { out.append(.signs(run)); run = [] }
            // “and” is written together with the next word in Arabic and Hebrew
            if word.hasPrefix("و") || word.hasPrefix("ו"), word.count > 3, word.hasPrefix("وال") || book.words[plain(word)] == nil && book.words[plain(String(word.dropFirst()))] != nil { out.append(.and); word.removeFirst() }
            if let c = word.first { let w = written(word), raw = hindi[w] ?? w; out.append(.word(raw.utf8.allSatisfy { $0 < 128 } ? raw : plain(raw), raw: raw, capital: c.isUppercase && word.contains { $0.isLowercase })); word = "" }
        }
        while i < s.count {
            let c = s[i]; i += 1
            if "([{【〔".contains(c) { if !inside { close() }; depth += 1; continue }
            if ")]}】〕".contains(c) { depth = max(0, depth - 1); continue }
            if depth > 0 && !inside { continue }
            // “комп’ютер”, “צ'אט”, “דוא״ל”: a part of the word
            if "'’ʼ׳״\"".contains(c), let l = word.unicodeScalars.last?.value, l >= 0x400 && l < 0x600, i < s.count, s[i].isLetter { continue }
            if let q = closers[c], let e = s[i...].firstIndex(where: { q.contains($0) }) { close(); out += folder(String(s[i..<e])) ?? [.name]; i = e + 1; dots = 0; continue }
            if c == "…" || c == "⋯" { dots = 3; close() } else if c == "." { dots += 1; close() } else if !c.isWhitespace { dots = 0 }
            if sign(c) { if !word.isEmpty { close() }; run.append(c) }
            else if c.isNumber { close(); if case .number? = out.last {} else if case .price? = out.last {} else { out.append(.number) } }
            else if c.isLetter, c != "ʼ" { if !run.isEmpty { close() }; word.append(c) }
            else if "'’ʼ".contains(c), word.count > 2, !word.hasSuffix("ll"), !word.hasSuffix("qu"), let e = Optional(s[i...].prefix { $0.isLetter }.count), 1...5 ~= e, word.lowercased() != "aujourd" {     // “Sepeti’ne”, “foto’s”, but not “dell’app”
                if ["i", "ı", "u", "ü", "yi", "yı", "yu", "yü"].contains(String(s[i..<i + e])) { close(); out.append(.word("'i", raw: "'i", capital: false)) }     // “Elif’i ara” calls her, “Google’da ara” looks there
                i += e
            }
            else if c.isCurrencySymbol {
                if word.count < 4 { word = "" }             // “US$”
                close()
                if let l = out.last, number(l) { out[out.count - 1] = .price } else if s[i...].first(where: { !$0.isWhitespace })?.isNumber ?? false { out.append(.price) }
            } else if c == "&" || c == "・" { close(); out.append(.and) } else if c == "/" { close(); out.append(.or) }
            else if "-‐‑".contains(c), i < s.count, s[i].isLetter, ["e", "nicht", "non", "niet", "inte", "icke", "ikke"].contains(word.lowercased()) || !word.isEmpty && hyphened.contains(plain(String(s[i...].prefix { $0.isLetter }))) { }       // “E-Mail”, “Ikke-gemte”, “iMessage-ben”
            else if c.isWhitespace || c == "," && (run.last?.unicodeScalars.first?.value ?? 0) >= 0xAC00, !run.isEmpty { if run.last != " " { run.append(" ") } }     // Korean has spaces, but not always the same ones
            else { close(); if ":,".contains(c), i < s.count, !s[i].isNumber { out.append(.mark(c == ":")) } }
        }
        close()
        if dots >= 3 || ":：".contains(s.last { !$0.isWhitespace } ?? " ") { return nil }
        return out.isEmpty && !inside ? cut(label, inside: true) : out
    }

    // MARK: reading them

    /// One word of a name, as one language knows it. `front`: an imperative of a language whose buttons else have the verb at the end. `end`: the last
    /// letter of an unknown word, for a German or Dutch adjective is known by it.
    private struct Item { var roles: UInt64, known = true, price = false, front = false, capital = false, end: Character = "-", words = 1, every = false
        var adjective: Bool { "enrsm".contains(end) }
    }
    private static func bits(_ w: W...) -> UInt64 { w.reduce(0) { $0 | $1.bit } }
    private static let verbs = bits(.send, .del, .buy, .pay, .out, .off, .book, .share, .sub, .fund, .clear, .cancel, .conf, .start, .leave, .end, .put, .swap, .reset, .plan, .keep, .open, .go, .allow, .empty)
    /// Hungarian: “Küldés Annának”, “Fizetés jelkóddal”, but “Törlés gomb”.
    private static let cases = ["al", "el", "ban", "ben", "bol", "rol", "tol", "nak", "nek", "ra", "re", "ba", "be", "hoz", "hez", "kent", "on", "en"]
    /// “Törlés”, “fájl törlése”: a deed as a noun comes last; anything else is an order and can stand in front, “Töröld Anna üzeneteit”.
    private static let nouns = ["as", "es", "asa", "ese", "tel", "tele", "cio", "csere", "csereje", "storno", "helyzet"]
    /// The same behind a hyphen: “Küldés SMS-ben”, “Fizetés Touch ID-val”.
    private static let hyphened: Set<String> = ["val", "vel", "nal", "nel", "lal", "lel", "jal", "jel", "tal", "tel", "ban", "ben", "bol", "rol", "tol", "nak", "nek", "hoz", "hez", "kent", "ra", "re", "ba", "be", "on", "en"]
    /// “All”: “Alle ausschalten”, “Выключить все” are about lamps and switches, not about the Mac.
    private static let every: Set<String> = ["alle", "alles", "tout", "tous", "toutes", "todo", "todos", "todas", "tudo", "tutto", "tutti", "tutte", "alla", "allt", "alt", "kaikki", "wszystko", "wszystkie", "все", "всі", "усі", "усе", "vse", "vsechno", "vsechny", "osszes", "mind", "tot", "toate", "ολα", "ολων", "ολες", "הכל", "הכול"]
    /// Words that say nothing about what is done to what.
    private static let small = bits(.fill, .now, .again, .free)
    private static let spanish = 3, italian = 4, turkish = 12, japanese = 15, chinese = 16, korean = 17, hungarian = 20, hebrew = 23, slavic: Set<Int> = [11, 13, 18, 19]
    /// The languages this Mac is set to.
    private static let home: Set<Int> = {
        let all = ["", "de", "fr", "es", "it", "pt", "nl", "sv", "da", "nb", "fi", "pl", "tr", "ru", "ar", "ja", "zh", "ko", "uk", "cs", "hu", "ro", "el", "he", "hi"]
        return Set(Locale.preferredLanguages.compactMap { l in all.firstIndex(of: String(l.prefix { $0 != "-" && $0 != "_" }).replacingOccurrences(of: "no", with: "nb")) })
    }()
    /// Words of the lists that English has as well: they do not show that a name is foreign.
    private static let english = Set("to a in is on for of no open s name at an account accounts text file photo photos time message messages home image error use was data mode video videos folder page as contact contacts mac start find note notes system send volume camera stop server don filter full options i link over menu wallet format style order mail notifications map do me l zoom c later invitation tag active n m total rate d feedback under computer session sessions conversation per side e plan ring journal min navigation via os feed non y comment upgrade chat transaction marker sending o z w team die upload modifier u cache begin installer poster am de en dos direct hat reservation des diagnostic lot man ga sur sim buffer site ad los ten j community solo till la se piano".split(separator: " ").map(String.init))

    /// The name as every language reads it that knows a word of it.
    private static func readings(_ label: String) -> [(lang: Int, items: [Item])] {
        guard label.count < 60, let p = cut(label), p.count < 16 else { return [] }
        let b = book, n = p.count; var langs: Set<Int> = []
        var hits: [[(n: Int, e: Entry, half: Int)]] = Array(repeating: [], count: n)      // how many words it takes; where the other half of “zet … uit” stands
        func word(_ i: Int) -> String? { if i < n, case .word(let w, _, _) = p[i] { return w }; return nil }
        for i in 0..<n {
            if case .signs(let r) = p[i] {
                let v = r.map { $0.unicodeScalars.first?.value ?? 0 }
                if v.contains(where: { $0 >= 0xAC00 }) { langs.insert(korean) } else { langs.insert(japanese); if !v.contains(where: { $0 >= 0x3040 && $0 < 0x3100 }) { langs.insert(chinese) } }
            }
            guard case .word(let name, let raw, _) = p[i], raw.first != "أُ" else { continue }        // “أُرسل” is “sent”
            let w = bare(name), loose = raw == name || (raw.unicodeScalars.first?.value ?? 0) > 0x24F
            hits[i] = (b.words[w] ?? []).filter { $0.raw == raw || loose && !$0.strict }.map { (1, $0, -1) }
            if b.starts.contains(w) {
                var key = w, j = i + 1
                // “Tout effacer” clears a list, “Effacer tout l’historique” is more
                while j < i + 5, let next = word(j) { key += " " + bare(next); j += 1; for e in b.words[key] ?? [] where j == n || e.roles != W.open.bit || !every.contains(w) && !every.contains(next) { hits[i].append((j - i, e, -1)) } }
            }
            for (other, e) in b.apart[w] ?? [] { if let j = (i..<n).last(where: { word($0) == other }) { hits[i].append((1, e, j)) } }
            if w.count > 4, let first = w.first, let last = w.last {
                for (s, e) in b.ends[last] ?? [] where w.hasSuffix(s) && !hits[i].contains(where: { $0.e.lang == e.lang }) { hits[i].append((1, e, -1)) }
                for (s, e) in b.stems[first] ?? [] where w.hasPrefix(s) && !hits[i].contains(where: { $0.e.lang == e.lang }) { hits[i].append((1, e, -1)) }
            }
            // “أرسلها”
            if hits[i].isEmpty, w.count > 4, w.hasSuffix("ها") { hits[i] = (b.words[String(w.dropLast(2))] ?? []).filter { $0.roles & verbs != 0 }.map { (1, $0, -1) } }
            // “Cómpralo”, “Eliminarli”
            if hits[i].isEmpty, w.count > 5, w != "mandala", let t = ["los", "las", "lo", "la", "li", "le", "se", "me"].first(where: w.hasSuffix) { for e in b.words[String(w.dropLast(t.count))] ?? [] where e.roles & verbs != 0 && (e.lang == spanish || e.lang == italian) { hits[i].append((1, e, -1)) } }
            // “לפח”, “מהקבוצה”, “השליחה”: with “the”, “to”, “from” in front a deed is a thing
            if hits[i].isEmpty, let v = w.unicodeScalars.first?.value, v >= 0x5D0, v < 0x5EB {
                for k in 1...2 where w.count > k + 1 && hits[i].isEmpty {
                    let head = w.prefix(k); guard head.allSatisfy({ "הלבמשכו".contains($0) }) else { break }
                    let more = head.contains("ל") ? W.to.bit : head.contains("מ") || head.contains("ב") ? W.near.bit : 0
                    hits[i] = (b.words[String(w.dropFirst(k))] ?? []).filter { $0.lang == hebrew }.map { e in (1, Entry(lang: hebrew, roles: (e.roles & verbs == 0 ? e.roles & ~W.later.bit : thing(e.roles)) | more, raw: e.raw, strict: false), -1) }
                }
            }
            // “Kapatın”, “ödeyin”
            if hits[i].isEmpty, w.count > 4, w.hasSuffix("in") || w.hasSuffix("un") {
                let stem = b.words[String(w.dropLast(2))] ?? b.words[String(w.dropLast(3))] ?? []
                hits[i] = stem.filter { $0.lang == turkish && $0.roles & verbs != 0 }.map { (1, $0, -1) }
            }
            for h in hits[i] { langs.insert(h.e.lang) }
        }
        if langs == [0] { return [] }
        langs.remove(0)
        return langs.map { lang in
            var items: [Item] = [], i = 0, own = 0, halves: Set<Int> = [], mark: (at: Int, colon: Bool)?
            while i < n {
                switch p[i] {
                case .number: items.append(Item(roles: W.fill.bit, end: "#"))
                case .price: items.append(Item(roles: W.fill.bit, price: true))
                case .and: items.append(Item(roles: W.and.bit))
                case .or: items.append(Item(roles: W.or.bit))
                case .name: items.append(Item(roles: 0, known: false, capital: true))
                case .mark(let colon): if mark == nil { mark = (items.count, colon) }
                case .signs(let r):
                    if "円元圆圓원".contains(r[0]), i > 0, number(p[i - 1]) { items.append(Item(roles: W.fill.bit, price: true)); items += split(Array(r.dropFirst()), lang) } else { items += split(r, lang) }
                case .word where halves.contains(i): items.append(Item(roles: W.fill.bit))
                case .word(let w, _, _) where money.contains(w) && (i > 0 && number(p[i - 1]) || i + 1 < n && number(p[i + 1])): items.append(Item(roles: W.fill.bit, price: true))
                case .word(let w, _, let capital):
                    // The most words at once, and all that they can mean; a verb in two halves before one of the same word.
                    var m = 0, roles: UInt64 = 0, half = -1
                    for h in hits[i] where h.e.lang == lang || h.e.lang == 0 && roles == 0 {
                        if h.n < m || half >= 0 && h.half < 0 { continue }
                        if h.n > m || h.half >= 0 && half < 0 { m = h.n; roles = 0 }
                        roles |= h.e.roles; half = max(half, h.half)
                        if h.e.lang == lang, h.e.roles & W.shy.bit == 0, !english.contains(w) { own += 1 }
                    }
                    if m > 0, w.hasPrefix("بال"), w.count > 5 { roles |= W.with.bit }        // “بالبطاقة”: with the card
                    if m == 0, lang == hungarian, let e = cases.first(where: { w.count > 4 && w.hasSuffix($0) }) { roles = e.hasSuffix("l") && !e.hasSuffix("ol") ? W.with.bit | W.near.bit : W.near.bit }
                    items.append(Item(roles: roles, known: m > 0, front: lang == hungarian ? !nouns.contains(where: (word(i + max(m, 1) - 1) ?? w).hasSuffix) : !w.hasSuffix("n") || word(i + 1) == "sie", capital: capital, end: m == 0 ? w.last ?? "-" : "-", words: max(m, 1), every: every.contains(bare(w)))); if half >= 0 { halves.insert(half) }
                    i += max(m, 1) - 1
                }
                i += 1
            }
            // “Sil: Tatil.jpg”, “削除: 休暇.jpg”, “Löschen, Urlaub.jpg”: where the verb comes last, what it is done to can follow behind a colon. “支払い: カード” is a heading.
            if let (c, colon) = mark, [.last, .tight].contains(lexicon[lang].0), let l = items[..<c].last(where: { !$0.known || $0.roles & ~(small | bits(.to, .near)) != 0 }),
               l.roles & verbs != 0, l.roles & bits(.paid, .order, .abo, .noun, .visit, .talk, .tail) == 0, colon || c == 1 && items[c...].contains(where: { $0.capital }),
               items[c...].allSatisfy({ $0.roles & (verbs | bits(.and, .talk, .tail)) == 0 }), items[c...].contains(where: { !$0.known || $0.roles & ~small != 0 }) { items = Array(items[c...]) + items[..<c].map { var i = $0; i.capital = false; return i } }
            // “Send til Tom” is Danish, “Send to Back” is not.
            if own == 0, items.contains(where: { !$0.known }) { for i in items.indices where items[i].roles & W.shy.bit != 0 { items[i] = Item(roles: 0, known: false) } }
            // “Létrehozás meghívás nélkül”: nobody is invited; “Küldés műholdon keresztül”
            if lang == hungarian { for i in items.indices.dropFirst() where items[i].roles == W.near.bit && items[i].known && !items[i - 1].known { items[i - 1].roles = W.near.bit; items[i].roles = W.fill.bit }
                for i in items.indices.dropFirst() where items[i].roles == W.without.bit { items[i - 1] = Item(roles: W.fill.bit); items[i].roles = W.fill.bit } }
            // “Безопасно удалить”, “Całkowicie usuń”: in front it says how
            if slavic.contains(lang), items.count > 1, !items[0].known, "оoe".contains(items[0].end), items[1].roles & bits(.del, .send, .pay, .buy, .empty, .clear, .cancel) != 0 { items[0] = Item(roles: W.fill.bit) }
            // “Замовлення підтверджую”, “Definitivně fotku smazat”: here the verb can come last as well
            if slavic.contains(lang), items.count > 1, let l = items.last, l.roles & verbs != 0, l.roles & W.go.bit == 0, items.dropLast().allSatisfy({ $0.known && $0.roles & (verbs | bits(.not, .without, .and, .or, .talk, .tail, .near)) == 0 }) { items.insert(items.removeLast(), at: 0) }
            return (lang, items)
        }
    }
    private static func number(_ p: Piece) -> Bool { if case .number = p { return true }; return false }
    /// Writing without spaces: always the longest word that fits. Where there is a space a word may reach over it, but then it ends where a word ends
    /// (“변경 사항을”: or right before the little word written together with it; not 이/가, “자동 결제가 … 시작” only tells).
    private static func split(_ text: [Character], _ lang: Int) -> [Item] {
        var out: [Item] = [], r: [Character] = [], gaps: [Int] = [], i = 0
        for c in text { if c == " " { gaps.append(r.count) } else { r.append(c) } }
        while i < r.count {
            var k = min(book.longest[r[i]] ?? 0, r.count - i), e: Entry?
            while k > 0 {
                if i + k == r.count || gaps.contains(i + k) || !gaps.contains(where: { $0 > i && $0 < i + k }) || gaps.contains(i + k + 1) && "을를의에로".contains(r[i + k]) { e = book.words[String(r[i..<i + k])]?.first { $0.lang == lang || $0.lang == 0 }; if lang == korean, k == 2, gaps.contains(i + 1), e?.roles == W.buy.bit { e = nil } }      // 매수 is to buy, 매 수 are copies
                if e != nil { break }; k -= 1
            }
            // 付款日, 付款时, 付款后, but 删除日历, 删除计时器 and 删除前后
            let after = out.isEmpty || out[out.count - 1].roles & verbs != 0
            if let e, k > 1 || i + 1 == r.count || e.roles != W.tail.bit && (after || e.roles != bits(.talk, .scope) && e.roles != bits(.and, .later)) { out.append(Item(roles: e.roles)); i += k } else { if out.last?.known ?? true { out.append(Item(roles: 0, known: false)) }; i += 1 }
        }
        return out
    }

    /// What the name does in the language that knows most of its words. Of two that know as many, the one that sees a risk.
    /// Is it made only of words that buttons use? Then it is one even as a text in a list: “Rechnung bezahlen”, but not “Milch kaufen”.
    static func knows(_ label: String) -> Bool { readings(label).contains { $0.items.allSatisfy { $0.known } } }
    static func risk(_ label: String) -> Risk.Kind? {
        var best = 0, top: [(lang: Int, items: [Item])] = []
        for r in readings(label) {
            // “No enviar”: a name that begins with a no is not read as “enviar no …”.
            let known = r.items.reduce(0) { $0 + ($1.known ? $1.words * 2 : 0) } + ((r.items.first?.roles ?? 0) & W.not.bit != 0 && r.items.contains { $0.roles & verbs != 0 } ? 1 : 0)
            if known >= best { if known > best { top = [] }; best = known; top.append(r) }
        }
        // “Apagar Bluetooth” turns it off on a Mac that is set to Spanish, though a Portuguese would delete something; but “Apagar 3 fotos” a Portuguese knows word for word.
        let own = top.filter { r in home.contains(r.lang) && r.items.contains { $0.roles & verbs != 0 } }.map(\.lang)
        if !own.isEmpty { top = top.filter { r in own.contains(r.lang) || r.items.allSatisfy { $0.known } } }
        return worst(top.map { judge($0.items, lexicon[$0.lang].0) })
    }

    private static func judge(_ all: [Item], _ order: Order) -> Risk.Kind? {
        // “Wurde gelöscht”, 最近削除, 支付成功: a sentence, a heading. Where the verb stands in front those begin with something else (“Supprimer les
        // vidéos que j’ai ajoutées” is an order), and 最近使った項目を消去, 删除未完成的项目 only say which ones.
        let lead = all.firstIndex { $0.roles & verbs != 0 } ?? all.count, last = all.lastIndex { $0.roles & verbs != 0 } ?? -1
        if order != .first, order != .north, all.indices.contains(where: { i in
            guard all[i].roles & W.talk.bit != 0 else { return false }
            // “Automatikus törlés” is a setting, “Automatikus letöltések törlése” deletes some
            if order == .tight || order == .last && all[i].roles & W.scope.bit != 0 && all[..<i].allSatisfy({ $0.known && $0.roles & ~small == 0 }) { return i >= last || all[(i + 1)..<last].allSatisfy { $0.known && $0.roles & ~small == 0 } }
            // “From …”: 从最近项目中移除. What is automatic or recent says no more than which: 移除自动下载.
            let from = all[0].roles & bits(.near, .talk) == W.near.bit
            return order == .last || all[i].roles & W.near.bit == 0 || i < lead && !from || i == all.count - 1
                || !from && all[i].roles & W.scope.bit == 0 && last > i && all[last].roles & W.noun.bit == 0 && (last == all.count - 1 || all[lead].roles & bits(.paid, .order, .noun) != 0)
        }) { return nil }
        // “Nicht sichern”, “Fermer sans enregistrer”: what was written is gone. (“Sin guardar” alone only says how it stands.)
        if order == .first, all.count == 2, all[0].roles & W.without.bit != 0 { return nil }
        for i in all.indices where all[i].roles & bits(.not, .without) != 0 && all[..<i].allSatisfy({ $0.known && $0.roles & W.talk.bit == 0 }) && (order != .tight || all[i].roles & W.without.bit != 0 || all[(i + 1)...].allSatisfy { $0.known && $0.roles & ~(small | W.keep.bit) == 0 }) {
            let next = all[(i + 1)...].first { order == .last && all[i].roles & W.without.bit != 0 ? $0.roles & W.keep.bit != 0 : $0.roles & ~bits(.to, .fill) != 0 || !$0.known }
            guard (all[i].roles | (next?.roles ?? 0) | (i > 0 && order != .first ? all[i - 1].roles : 0)) & W.keep.bit != 0 else { continue }
            let without = all[i].roles & W.without.bit != 0, what = all.indices.filter { $0 != i && all[$0].roles & W.keep.bit == 0 && !(without && $0 < i) }
            // “Drucken ohne Speichern”, “Salva senza registrare”, “Verlauf nicht speichern”
            let idle = all.indices.contains { all[$0].roles & bits(.open, .end, .go, .leave) == W.open.bit || $0 < i && all[$0].roles & W.keep.bit != 0 }
            if without ? order != .tight && idle : what.contains(where: { all[$0].roles & W.data.bit != 0 }) { continue }
            if what.contains(where: { all[$0].roles & bits(.edits, .file) != 0 }) || what.allSatisfy({ all[$0].known && all[$0].roles & (without ? bits(.noun) : bits(.noun, .account, .to, .with, .near)) == 0 }) { return .delete }
        }
        // “Hinzufügen/Entfernen”, “Kaufen oder leihen” name a choice
        let sides = all.split { $0.roles & W.or.bit != 0 }
        if sides.count > 1, sides.filter({ $0.contains { $0.roles & verbs != 0 } }).count > 1 { return nil }
        // “… 后 …”, “… 후 …”: once that is done; only what comes behind it is done now
        let then = all.lastIndex { $0.roles & bits(.and, .later) == bits(.and, .later) }.map { $0 + 1 } ?? 0
        let parts = all[then...].split { $0.roles & W.and.bit != 0 }.map(Array.init)
        // 确认并付款 pays, 配送和付款 is a heading, and so is “Versand und Bezahlen”; “Kamera ein- und ausschalten” is about the camera
        return worst(parts.indices.map { i in order == .last && parts[i].count == 1 && parts.indices.contains { j in j != i && parts[j].allSatisfy { $0.known && $0.roles & (verbs | small) == 0 } } ? nil : act(parts[i], order, only: parts.count == 1, deeds: parts.indices.allSatisfy { j in j == i || parts[j].contains { $0.roles & verbs != 0 && $0.roles & bits(.noun, .abo, .order, .paid) == 0 } }) })
    }
    private static func worst(_ k: [Risk.Kind?]) -> Risk.Kind? { [.pay, .delete, .send, .power].first { k.contains($0) } }
    /// The verb a name is about, and what it is done to. `only`: it is the whole name; `deeds`: the other parts of the name have a verb of their own.
    private static func act(_ p: [Item], _ order: Order, only: Bool, deeds: Bool) -> Risk.Kind? {
        func at(_ i: Int, _ m: UInt64) -> Bool { p.indices.contains(i) && p[i].roles & m != 0 }
        func slight(_ i: Int, _ more: UInt64 = bits(.scope, .or)) -> Bool { p[i].known && p[i].roles & ~(small | more) == 0 }
        // “Confirmar antes de eliminar”: only what comes before that is done now
        if order == .first || order == .north, let i = p.firstIndex(where: { $0.roles & bits(.later, .near) == bits(.later, .near) }) { return act(Array(p[..<i]), order, only: only, deeds: deeds) }
        let v = p.indices.filter { at($0, verbs) }
        /// A no before an adjective belongs to that one: “Nicht benutzte Dateien löschen”, “Slet ikke gemte billeder”, but “Slet ikke billeder”.
        func other(_ i: Int) -> Bool {
            guard p.indices.contains(i), !p[i].capital else { return false }
            if order == .north { return p[i].end == "e" && i + 1 < p.count }
            return p[i].adjective || "td".contains(p[i].end) && i + 1 < p.count || order == .any && i - 1 > v.first ?? i && v.last == v.first
        }
        if p.indices.contains(where: { at($0, W.later.bit) || order != .first && at($0, W.not.bit) && !other($0 + 1) }) { return nil }
        guard let first = v.first, let last = v.last else {
            // “In den Papierkorb”, “Nel cestino”, “Ordine con obbligo di pagamento”: the verb goes without saying.
            let u = p.reduce(0) { $0 | $1.roles }
            return p.contains { $0.roles & bits(.trash, .to) == bits(.trash, .to) } && p.allSatisfy({ $0.known }) ? .delete : u & W.order.bit != 0 && u & W.now.bit != 0 && p.allSatisfy({ $0.known }) ? .pay : nil
        }
        let leads = p[..<first].indices.allSatisfy { slight($0) }; var h = first
        switch order {
        // “3 invitați” are guests, “Alla köp” purchases
        case .first, .north: if !leads || first > 0 && p[first - 1].end == "#" || order == .north && !p[..<first].indices.allSatisfy({ slight($0, 0) && !p[$0].every }) { return nil }
        case .any: if at(0, W.near.bit), !at(0, W.talk.bit) { h = last }; if at(0, W.go.bit) || at(h + 1, W.tail.bit) && !at(h + 1, W.noun.bit) { return nil }
        case .tight: h = last; if at(0, W.go.bit) && at(0, W.open.bit) || at(h - 1, W.talk.bit) || !p[(h + 1)...].indices.allSatisfy({ slight($0, 0) }) { return nil }
        case .last:
            if !leads || !p[first].front { h = last }
            // “Weiter zum Bezahlen”, “Zum Löschen wischen”; “Senden an Tom”, but no “Löschen Taste”
            if at(0, W.go.bit) || at(0, bits(.tail, .factory)) && at(1, bits(.to, .near)) || at(h - 1, W.to.bit) && !at(h - 1, W.trash.bit) { return nil }
            // “Kontaktloses Bezahlen”, “Persische Zahlen”: a noun
            if h > 0, p[h].capital, p[h - 1].adjective { return nil }
            if h != first || !leads || !p[h].front, h + 1 < p.count, !at(h + 1, bits(.to, .with, .without, .near)) && (p[p.count - 1].known || !at(p.count - 1, W.near.bit)) || at(0, W.near.bit), p[(h + 1)...].contains(where: { !$0.known || $0.roles & W.tail.bit != 0 }) { return nil }
        }
        var rest: UInt64 = 0, alone = true, price = false
        for i in p.indices { if p[i].price { price = true }; if i != h { rest |= p[i].roles; if !slight(i, 0) { alone = false } } }
        func does(_ w: W...) -> Bool { w.contains { p[h].roles & $0.bit != 0 } }
        func to(_ w: W...) -> Bool { w.contains { rest & $0.bit != 0 } }
        if at(h + 1, W.talk.bit), at(h + 1, W.tail.bit) { return nil }      // “Logout non riuscito”
        /// Whether such a thing itself is what it is done to: “Konto schließen”, but not “Mitteilungen für dieses Konto ausschalten”, “关闭此账户的通知”
        /// or “Finalizar a configuração do plano”. `loose`: also behind a preposition, “Zrezygnuj z subskrypcji”, “Deconectare de pe toate dispozitivele”.
        func itself(_ w: W..., loose: Bool = false) -> Bool {
            let m = w.reduce(0) { $0 | $1.bit }, links = bits(.to, .with) | (order == .last ? W.near.bit : 0), more = bits(.scope, .or) | (order == .last ? 0 : W.near.bit)
            func link(_ k: Int) -> Bool { at(k, links) && !at(k, W.fill.bit) }      // the Portuguese “a” is an article as well
            /// Behind “for” or “with”; in Turkish and Hindi in front of it.
            func led(_ i: Int) -> Bool {
                if order == .tight || order == .any { return order == .tight && at(i + 1, W.to.bit) }
                var k = i - 1; while k >= 0, k > i - 4, k != h, !link(k), !p[k].known || slight(k, more | links) { k -= 1 }
                return k != h && link(k)
            }
            func thing(_ i: Int) -> Bool { p[i].known && p[i].roles & m == 0 && p[i].roles & ~(small | links | bits(.near, .scope, .or, .talk, .noun)) != 0 }
            return p.indices.contains { i in
                guard i != h, at(i, m), !at(i, W.to.bit) && !led(i) || loose && !p.indices.contains(where: { $0 != h && thing($0) && !led($0) }) else { return false }
                // In Chinese the owner stands in front: “… 账户的通知”, but “重启电脑以完成安装”
                if order == .any, i > h { return !(p[(i + 1)...].indices.first { !slight($0) }.map { thing($0) && (!at($0, verbs) || at($0, W.tail.bit)) } ?? false) }
                return !(i < h ? i + 1 ..< h : h + 1 ..< i).contains { thing($0) && !led($0) }      // “Computer zum Aktualisieren neu starten” is the computer
            }
        }
        /// Whether nobody misses what it is about. “Eliminar mensaje de texto” is about a message, 検索履歴を削除 about a history; only an adjective may stand
        /// before the harmless word (“Supprimer les anciens filtres”), or what is taken out of the favourites.
        func mild() -> Bool {
            guard to(.light) else { return false }
            func thing(_ i: Int) -> Bool { !p[i].known || p[i].roles & ~(small | bits(.near, .to, .with, .talk)) != 0 }
            if p.contains(where: { $0.roles & bits(.light, .aside) == bits(.light, .aside) }) { return true }
            switch order {
            case .first: return p[(p.indices.first { $0 > h && thing($0) } ?? h)...].first { $0.known }.map { $0.roles & W.light.bit != 0 } ?? false
            case .tight: return at(p[..<h].indices.last(where: thing) ?? h, W.light.bit)
            default: return !to(.data, .account, .trash, .order, .group)
            }
        }
        let now = price || to(.now), secret = p.contains { $0.roles & bits(.noun, .data) == bits(.noun, .data) }
        // “Medier og kjøp”: purchases; but “Samle inn og send” sends
        if does(.shy) && !(order == .north && does(.send)) || does(.feed) && !now, alone, !deeds { return nil }
        // A word that is a thing as well (“Compra”, 決済, 支付) is meant as a verb when it stands alone, behind を, or in front of what is paid
        // or bought (“Compra tu entrada”, but “Compra de entradas”, “Compra segura”, 付款已过期), or behind whom it is for (给朋友转账) or where (在京东购买, 从通讯录邀请好友).
        if does(.paid, .order, .abo, .noun), at(h + 1, W.talk.bit) || !(deeds && (alone || to(.now, .with, .money) || to(.paid) && to(.request)) || order == .tight && at(h - 1, W.near.bit) || order == .any && deeds && (leads || p[0].roles & bits(.to, .fill) == bits(.to, .fill) && !at(h - 1, W.talk.bit) && p[(h + 1)...].indices.allSatisfy { slight($0) || h > 1 && !at(h - 1, W.noun.bit) && p[$0].roles == W.noun.bit }) && !to(.tail)
            || order == .first && deeds && h == 0 && does(.buy) && !slight(1, bits(.to, .with, .tail))) { return nil }
        if does(.end), itself(.abo) { return to(.feed) ? nil : .delete }
        // Pays (“Bestand overschrijven” is to overwrite it, “Geld overschrijven” to transfer it)
        if does(.pay), does(.swap), to(.file) { return .delete }
        if does(.pay) || does(.buy) && !to(.again), !p[(h + 1)...].contains(where: { $0.roles & W.tail.bit != 0 }) { return .pay }
        if does(.send, .fund, .put), to(.money) || price && !does(.put) || does(.send) && to(.paid, .order) && !to(.request) { return .pay }
        if does(.conf), !to(.tail, .factory), !(does(.allow) && to(.request)), to(.paid, .money, .buy, .pay) || itself(.abo) || price || to(.order) && !does(.again) { return .pay }
        // … but “Activer pour ce forfait”
        if does(.start, .sub), to(.abo), !to(.tail), does(.sub) || !at(h + 1, W.to.bit) { return .pay }
        if does(.sub), now, !to(.free, .feed) { return .pay }
        if does(.book), deeds, alone || to(.with) && p.allSatisfy({ $0.known }) { return .pay }
        // Deletes
        // “Descartar” is to discard and, of a notice nobody knows here, to dismiss
        if does(.del), !mild(), !does(.open) || alone || to(.data, .edits, .file, .noun, .order) { return .delete }
        if does(.clear, .empty), to(.trash, .data, .edits, .account, .mac) || does(.empty) && alone { return .delete }
        // “Bewerbung zurückziehen”, but “Bewerbung abbrechen” only leaves the page
        if does(.cancel), does(.fund) && to(.request) || itself(.order, .abo, .account, .visit, loose: true) && !to(.feed) || to(.edits) && !does(.open) && !p.contains(where: { $0.roles & bits(.open, .edits) == W.open.bit }), !to(.send, .del, .paid, .erasure, .dispatch) { return .delete }
        if does(.leave) && to(.group) || does(.end) && itself(.account) && !to(.tail, .session) && !secret || does(.put, .send) && to(.trash) || does(.reset) && (to(.mac) || to(.edits) && !does(.open) || to(.factory) && (to(.erasure) || !does(.open) && p.allSatisfy { $0.known })) || does(.conf) && !does(.again) && to(.del, .erasure) { return .delete }
        if does(.swap), only, p.count == 1 || to(.file) { return .delete }
        // Sends
        if does(.send), !to(.aside) { return .send }
        if does(.share) && now && alone || does(.start) && to(.call) && !does(.open) && !to(.light) || does(.plan, .conf) && to(.send, .dispatch) && !to(.aside, .call) { return .send }
        // Ends the session
        if does(.out), !to(.feed), !does(.leave) || only && alone || to(.account, .session) { return .power }
        if does(.off) && (deeds && alone && !p.contains { $0.every } || (itself(.mac, .account) || itself(.session, loose: true)) && !to(.noun) && !at(h + 1, bits(.to, .with))) || does(.end, .leave) && itself(.session, loose: true) && !to(.light) && !p.indices.contains(where: { i in at(i, W.session.bit) && (1...2).contains { k in at(i - k, bits(.to, .with)) && !at(i - k, W.near.bit) } }) || does(.leave) && to(.account) || does(.conf) && to(.out, .off) { return .power }
        return nil
    }

    /// An English pattern can catch a name of another language: “Bei PayPal anmelden”, “Wallet & Apple Pay”, the Danish “Send ikke”.
    /// True when a language knows every word of it and sees no harm. “Weiter mit PayPal” stays what it is.
    static func clears(_ label: String) -> Bool {
        readings(label).contains { r in
            let u = r.items.reduce(0) { $0 | $1.roles }
            guard r.items.allSatisfy({ $0.known }), judge(r.items, lexicon[r.lang].0) == nil else { return false }
            return u & W.brand.bit == 0 ? u & verbs != 0 : u & bits(.open, .not) != 0 || u & W.noun.bit != 0 && u & (verbs | W.with.bit) == 0
        }
    }

    /// “Allow”, as the button of a permission question says it. Every word has to belong to it, for a chat can be called “Autoriser les invités”.
    static func allows(_ label: String) -> Bool {
        let all = readings(label), size: ([Item]) -> Int = { $0.reduce(0) { $0 + ($1.known ? $1.words : 0) } }
        // “No permitir” begins with a no; “Ne plus demander” only for a Hungarian, who knows no other word of it
        let no = all.filter { ($0.items.first?.roles ?? 0) & W.not.bit != 0 }.map { size($0.items) }.max() ?? 0
        return all.contains { r in
            let u = r.items.reduce(0) { $0 | $1.roles }
            return u & W.allow.bit != 0 && size(r.items) > no && u & W.not.bit == 0 && r.items.allSatisfy { $0.known && $0.roles & bits(.talk, .scope) != W.talk.bit && ($0.roles & (small | bits(.allow, .scope, .near, .to)) != 0 || $0.roles == W.with.bit) }
        }
    }
}
