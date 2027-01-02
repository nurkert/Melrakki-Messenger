// SPDX-License-Identifier: AGPL-3.0-or-later

// A bridge to an invented service. The framework is the real one, unchanged, so
// its bot talks like those of WhatsApp or Signal; only the service behind it is
// made up. Nothing here reaches the network.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"hash/fnv"
	"os"
	"reflect"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"go.mau.fi/util/configupgrade"
	"maunium.net/go/mautrix/bridgev2"
	"maunium.net/go/mautrix/bridgev2/commands"
	"maunium.net/go/mautrix/bridgev2/database"
	"maunium.net/go/mautrix/bridgev2/matrix/mxmain"
	"maunium.net/go/mautrix/bridgev2/networkid"
	"maunium.net/go/mautrix/bridgev2/simplevent"
	"maunium.net/go/mautrix/bridgev2/status"
	"maunium.net/go/mautrix/event"
	"maunium.net/go/mautrix/id"
)

// How long the service takes until something happens on "the other device".
const pause = 1500 * time.Millisecond

// What signs in. Everything else is refused.
const (
	rightCode     = "12345"
	rightPassword = "right horse"
	rightCookie   = "invented-right"
)

// People whose ID is no telephone number, as many have at WhatsApp, with the
// number that the service says to the bridge. The second has none.
var inner = map[networkid.UserID]string{
	"lid-91827364550111": "+4915550100200",
	"lid-91827364550112": "",
}

// What the framework passes on as identifiers, in the form of mautrix-whatsapp.
func identifiers(person networkid.UserID) []string {
	if number := inner[person]; number != "" {
		return []string{"tel:" + number}
	}
	return nil
}

type connector struct {
	br *bridgev2.Bridge
	// By the user who has said it.
	features sync.Map
}

func (c *connector) Init(br *bridgev2.Bridge) {
	c.br = br
	br.Commands.(*commands.Processor).AddHandlers(
		&commands.FullHandler{Name: "all-commands", Func: c.listCommands},
		&commands.FullHandler{Name: "restart", Func: func(*commands.Event) { os.Exit(0) }},
		&commands.FullHandler{Name: "forget", Func: func(ce *commands.Event) {
			// An account belongs to one person only, until this frees it.
			user, err := br.GetExistingUserByMXID(ce.Ctx, id.UserID(ce.RawArgs))
			if err == nil && user != nil {
				for _, login := range user.GetUserLogins() {
					login.Logout(ce.Ctx)
				}
			}
			ce.Reply("Forgotten")
		}},
		// What the chats of the user take, as JSON in the words of the event, until
		// this says something else.
		&commands.FullHandler{Name: "take", Func: c.setFeatures},
	)
}

func (c *connector) setFeatures(ce *commands.Event) {
	said := &event.RoomFeatures{}
	if err := json.Unmarshal([]byte(ce.RawArgs), said); err != nil {
		ce.Reply("No JSON")
		return
	}
	c.features.Store(ce.User.MXID, said)
	for _, login := range ce.User.GetUserLogins() {
		chats, err := c.br.DB.UserPortal.GetAllForLogin(ce.Ctx, login.UserLogin)
		if err != nil {
			ce.Reply("Failed")
			return
		}
		for _, chat := range chats {
			if portal, err := c.br.GetExistingPortalByKey(ce.Ctx, chat.Portal); err == nil && portal != nil {
				portal.UpdateCapabilities(ce.Ctx, login, true)
			}
		}
	}
	ce.Reply("Taken")
}
func (c *connector) Start(context.Context) error        { return nil }
func (c *connector) GetDBMetaTypes() database.MetaTypes { return database.MetaTypes{} }
func (c *connector) GetConfig() (string, any, configupgrade.Upgrader) {
	return "{}\n", &struct{}{}, configupgrade.NoopUpgrader
}
func (c *connector) GetBridgeInfoVersion() (int, int) { return 1, 1 }
func (c *connector) GetName() bridgev2.BridgeName {
	return bridgev2.BridgeName{
		DisplayName: "Example", NetworkURL: "https://example.com", NetworkID: "example",
		BeeperBridgeType: "example.invalid/simulated", DefaultCommandPrefix: "!ex",
	}
}
func (c *connector) GetCapabilities() *bridgev2.NetworkGeneralCapabilities {
	return &bridgev2.NetworkGeneralCapabilities{Provisioning: bridgev2.ProvisioningCapabilities{
		ResolveIdentifier: bridgev2.ResolveIdentifierCapabilities{
			CreateDM: true, LookupPhone: true, ContactList: true, Search: true,
		},
		GroupCreation: map[string]bridgev2.GroupTypeCapabilities{"group": {
			TypeDescription: "a group",
			Name:            bridgev2.GroupFieldCapability{Allowed: true, Required: true, MaxLength: 30},
			Participants:    bridgev2.GroupFieldCapability{Allowed: true, Required: true, MinLength: 2},
		}},
	}}
}
func (c *connector) LoadUserLogin(_ context.Context, ul *bridgev2.UserLogin) error {
	a := &account{ul: ul, connector: c}
	a.isIn.Store(true)
	ul.Client = a
	return nil
}

// All words that the framework takes as a command, with their aliases, which
// the help does not name.
func (c *connector) listCommands(ce *commands.Event) {
	var names []string
	processor := reflect.ValueOf(c.br.Commands).Elem()
	for _, field := range []string{"handlers", "aliases"} {
		for _, key := range processor.FieldByName(field).MapKeys() {
			names = append(names, key.String())
		}
	}
	names = slices.DeleteFunc(names, func(name string) bool {
		return name == "all-commands" || name == "restart" || name == "forget" || name == "take"
	})
	slices.Sort(names)
	ce.Reply("All commands: %s", strings.Join(names, " "))
}

var flows = []string{"qr", "qr-timeout", "code", "phone", "cookies", "page", "select", "approve", "passkey", "late", "fail"}

func (c *connector) GetLoginFlows() (out []bridgev2.LoginFlow) {
	for _, flow := range flows {
		out = append(out, bridgev2.LoginFlow{ID: flow, Name: flow, Description: "Example flow " + flow})
	}
	return
}
func (c *connector) CreateLogin(_ context.Context, user *bridgev2.User, flow string) (bridgev2.LoginProcess, error) {
	return &login{user: user, flow: flow}, nil
}

type login struct {
	user  *bridgev2.User
	flow  string
	codes int
	phone string
	// What answers like mautrix-instagram v26.11: the account is connected only
	// after the bot has said that it is there, and by another sentence.
	isSlow bool
}

func ask(id, instructions string, fields ...bridgev2.LoginInputDataField) *bridgev2.LoginStep {
	return &bridgev2.LoginStep{
		Type: bridgev2.LoginStepTypeUserInput, StepID: id, Instructions: instructions,
		UserInputParams: &bridgev2.LoginUserInputParams{Fields: fields},
	}
}
func show(id, instructions string, kind bridgev2.LoginDisplayType, data string) *bridgev2.LoginStep {
	return &bridgev2.LoginStep{
		Type: bridgev2.LoginStepTypeDisplayAndWait, StepID: id, Instructions: instructions,
		DisplayAndWaitParams: &bridgev2.LoginDisplayAndWaitParams{Type: kind, Data: data},
	}
}
func askPassword(instructions string) *bridgev2.LoginStep {
	return ask("password", instructions, bridgev2.LoginInputDataField{
		Type: bridgev2.LoginInputFieldTypePassword, ID: "password", Name: "Password",
	})
}
func askCode(instructions, description string) *bridgev2.LoginStep {
	return ask("code", instructions, bridgev2.LoginInputDataField{
		Type: bridgev2.LoginInputFieldType2FACode, ID: "code", Name: "Code", Description: description,
	})
}

func (l *login) nextQR() *bridgev2.LoginStep {
	l.codes++
	return show("qr", "Scan the QR code with the Example app", bridgev2.LoginDisplayTypeQR,
		fmt.Sprintf("https://example.com/link#invented-%d", l.codes))
}

func (l *login) Cancel() {}

func (l *login) Start(context.Context) (*bridgev2.LoginStep, error) {
	switch l.flow {
	case "qr", "qr-timeout":
		return l.nextQR(), nil
	case "late":
		// Some bridges stay silent until the service answers, and cannot be
		// cancelled before that.
		time.Sleep(3 * pause)
		return l.nextQR(), nil
	case "phone", "code":
		return ask("phone", "", bridgev2.LoginInputDataField{
			Type: bridgev2.LoginInputFieldTypePhoneNumber, ID: "phone",
			Name: "Phone number", Description: "Include the country code with +",
		}), nil
	case "cookies":
		cookie := func(name string) bridgev2.LoginCookieField {
			return bridgev2.LoginCookieField{ID: name, Required: true, Sources: []bridgev2.LoginCookieFieldSource{
				{Type: bridgev2.LoginCookieTypeCookie, Name: name, CookieDomain: "example.com"},
			}}
		}
		return &bridgev2.LoginStep{
			Type: bridgev2.LoginStepTypeCookies, StepID: "cookies",
			Instructions: "Enter a JSON object with your cookies, or a cURL command copied from browser devtools.",
			CookiesParams: &bridgev2.LoginCookiesParams{
				URL: "https://example.com/login", Fields: []bridgev2.LoginCookieField{cookie("sessionid"), cookie("csrftoken")},
			},
		}, nil
	case "page":
		// The invented service of prototypes/web and tool/test_web.sh, whose page
		// a real web engine can show. The form is that of mautrix-instagram
		// v26.11, pkg/igconnector/login.go: cookies of one domain, some of them
		// optional, and the address at which it is over.
		cookie := func(name string, required bool) bridgev2.LoginCookieField {
			return bridgev2.LoginCookieField{ID: name, Required: required, Sources: []bridgev2.LoginCookieFieldSource{
				{Type: bridgev2.LoginCookieTypeCookie, Name: name, CookieDomain: "service.test"},
			}}
		}
		return &bridgev2.LoginStep{
			Type: bridgev2.LoginStepTypeCookies, StepID: "page",
			Instructions: "Enter a JSON object with your cookies, or a cURL command copied from browser devtools.",
			CookiesParams: &bridgev2.LoginCookiesParams{
				URL:               "https://www.service.test/login",
				Fields:            []bridgev2.LoginCookieField{cookie("session", true), cookie("visible", true), cookie("extra", false)},
				WaitForURLPattern: `^https://www\.service\.test/home(?:\?.*)?$`,
			},
		}, nil
	case "select":
		return ask("way", "Choose how to continue.",
			bridgev2.LoginInputDataField{
				Type: bridgev2.LoginInputFieldTypeSelect, ID: "way", Name: "Verification method",
				Pattern: "^(sms|app)$", Options: []string{"sms", "app"},
			},
			bridgev2.LoginInputDataField{
				Type: bridgev2.LoginInputFieldTypeUsername, ID: "nickname", Name: "Nickname", Optional: true,
			}), nil
	case "approve":
		return show("approve", "Approve the sign-in in the Example app", bridgev2.LoginDisplayTypeNothing, ""), nil
	case "passkey":
		return &bridgev2.LoginStep{
			Type: bridgev2.LoginStepTypeWebAuthn, StepID: "passkey",
			WebAuthnParams: &bridgev2.LoginWebAuthnParams{
				URL: "https://example.com", PublicKey: json.RawMessage(`{"challenge":"aW52ZW50ZWQ","rpId":"example.com"}`),
			},
		}, nil
	}
	return nil, errors.New("failed to connect to Example: connection refused")
}

func (l *login) SubmitUserInput(ctx context.Context, input map[string]string) (*bridgev2.LoginStep, error) {
	if phone := input["phone"]; phone != "" {
		l.phone = phone
		if l.flow == "code" {
			return show("pairing", "Input the pairing code in the Example app", bridgev2.LoginDisplayTypeCode, "ABCD-EFGH"), nil
		}
		return askCode("Enter the login code Example sent you", "The code was sent to your phone via SMS"), nil
	}
	if code := input["code"]; code != "" {
		if code != rightCode {
			return askCode("Incorrect code", ""), nil
		}
		return askPassword("You have two-factor authentication enabled."), nil
	}
	if password := input["password"]; password != "" {
		if password != rightPassword {
			return askPassword("Incorrect password, please try again."), nil
		}
		return l.done(ctx)
	}
	switch input["way"] {
	case "sms":
		return askCode("Enter the login code Example sent you", ""), nil
	case "app":
		return show("emoji", "Compare the emoji", bridgev2.LoginDisplayTypeEmoji, "🐢"), nil
	}
	return nil, errors.New("nothing entered")
}

// An account at the page of the service: the same person comes to the same one
// again, unless the session is one of another account.
func (l *login) submitPage(ctx context.Context, session string) (*bridgev2.LoginStep, error) {
	hash := fnv.New32a()
	_, _ = hash.Write([]byte(l.user.MXID))
	number := hash.Sum32()
	l.isSlow = true
	switch {
	case strings.HasPrefix(session, "wrong"):
		return nil, errors.New("Checkpoint required, please check the official website or app and then try again")
	case strings.HasPrefix(session, "limited"):
		return nil, errors.New("rate limited by Example")
	case strings.HasPrefix(session, "other"):
		number++
	}
	l.phone = fmt.Sprintf("+1555%07d", number%10000000)
	if strings.HasPrefix(session, "factor") {
		return askCode("Enter the login code Example sent you", ""), nil
	}
	return l.done(ctx)
}

func (l *login) SubmitCookies(ctx context.Context, cookies map[string]string) (*bridgev2.LoginStep, error) {
	if l.flow == "page" {
		return l.submitPage(ctx, cookies["session"])
	}
	if cookies["sessionid"] != rightCookie {
		return nil, errors.New("Checkpoint required, please check the official website or app and then try again")
	}
	l.phone = "+15550104"
	return l.done(ctx)
}

func (l *login) SubmitWebAuthnResponse(ctx context.Context, _ json.RawMessage) (*bridgev2.LoginStep, error) {
	return l.done(ctx)
}

func (l *login) Wait(ctx context.Context) (*bridgev2.LoginStep, error) {
	select {
	case <-ctx.Done():
		return nil, ctx.Err()
	case <-time.After(pause):
	}
	switch {
	case l.flow == "qr" && l.codes < 3, l.flow == "qr-timeout" && l.codes < 2:
		return l.nextQR(), nil
	case l.flow == "qr":
		return askPassword("You have two-factor authentication enabled."), nil
	case l.flow == "qr-timeout", l.flow == "late":
		return nil, errors.New("Login process timed out")
	}
	return l.done(ctx)
}

func (l *login) done(ctx context.Context) (*bridgev2.LoginStep, error) {
	if l.phone == "" {
		l.phone = "+15550100"
	}
	ul, err := l.user.NewLogin(ctx, &database.UserLogin{
		ID: networkid.UserLoginID(strings.TrimPrefix(l.phone, "+")), RemoteName: l.phone,
		RemoteProfile: status.RemoteProfile{Phone: l.phone, Name: "Anna Example"},
	}, nil)
	if err != nil {
		return nil, err
	}
	said := "Successfully logged in as " + l.phone
	if l.isSlow {
		said = fmt.Sprintf("Logged in as Anna Example (%s)", ul.ID)
		ul.BridgeState.Send(status.BridgeState{StateEvent: status.StateConnecting})
		go func() {
			time.Sleep(pause)
			ul.Client.Connect(ul.Log.WithContext(ul.Bridge.BackgroundCtx))
		}()
	} else {
		ul.Client.Connect(ctx)
	}
	return &bridgev2.LoginStep{
		Type: bridgev2.LoginStepTypeComplete, StepID: "complete", Instructions: said,
		CompleteParams: &bridgev2.LoginCompleteParams{UserLoginID: ul.ID, UserLogin: ul},
	}, nil
}

type account struct {
	ul        *bridgev2.UserLogin
	connector *connector
	isIn      atomic.Bool
	// What was refused once.
	refused sync.Map
}

// The person that stands for the account. It is not called like the account, which
// is a telephone number: so it is at WhatsApp.
func (a *account) self() networkid.UserID {
	return networkid.UserID("lid-" + string(a.ul.ID))
}

func (a *account) Connect(context.Context) {
	a.ul.BridgeState.Send(status.BridgeState{StateEvent: status.StateConnected})
}
func (a *account) Disconnect()                  {}
func (a *account) IsLoggedIn() bool             { return a.isIn.Load() }
func (a *account) LogoutRemote(context.Context) {}
func (a *account) IsThisUser(_ context.Context, user networkid.UserID) bool {
	return user == a.self()
}
func (a *account) GetUserInfo(_ context.Context, ghost *bridgev2.Ghost) (*bridgev2.UserInfo, error) {
	name := "Person " + string(ghost.ID)
	return &bridgev2.UserInfo{Name: &name, Identifiers: identifiers(ghost.ID)}, nil
}
func (a *account) GetCapabilities(context.Context, *bridgev2.Portal) *event.RoomFeatures {
	if said, ok := a.connector.features.Load(a.ul.UserMXID); ok {
		return said.(*event.RoomFeatures)
	}
	return &event.RoomFeatures{}
}

// Whoever is written to repeats it, so a test sees what the bridge could read,
// and has a message that somebody at the service has written.
func (a *account) HandleMatrixMessage(_ context.Context, msg *bridgev2.MatrixMessage) (*bridgev2.MatrixMessageResponse, error) {
	now := time.Now()
	number := networkid.MessageID(fmt.Sprint(now.UnixNano()))
	if err := a.refuse(msg.Content.Body); err != nil {
		return nil, err
	}
	if msg.Content.Body == staySilent {
		// Neither taken nor refused, and nobody will say more.
		return &bridgev2.MatrixMessageResponse{Pending: true}, nil
	}
	a.obey(msg.Portal, number, msg.Content.Body)
	a.repeat(msg.Portal, number, "Got: "+msg.Content.Body)
	return &bridgev2.MatrixMessageResponse{DB: &database.Message{
		ID: number, SenderID: networkid.UserID(a.ul.ID), Timestamp: now,
	}}, nil
}

// What a message can ask for that happens at the service, by its first words.
const (
	writeAsMe     = "On the phone: "
	correctMine   = "Correct mine: "
	correctTheirs = "Correct yours: "
	writeLater    = "In a while: " // the person there does, when whoever asked for it can be gone
)

// What a message can ask for about the chat itself, as the whole text.
const (
	becomeRequest = "Become a request"
	refuseBlock   = "Refuse the next block"
)

// What a message can ask for that keeps it from the service, as the whole text.
const (
	staySilent      = "Say nothing"
	refuseLarge     = "Refuse: too large"
	refuseSignedOut = "Refuse: signed out"
	refuseOnce      = "Refuse once: " // and take the same words the next time
	refusePerhaps   = "Lose the answer"
)

func (a *account) refuse(body string) error {
	switch body {
	case refuseLarge:
		// As the framework words it.
		return fmt.Errorf("%w: 240.0 MiB is larger than the maximum of 100.0 MiB", bridgev2.ErrMediaTooLarge)
	case refuseSignedOut:
		return bridgev2.WrapErrorInStatus(fmt.Errorf("you're %w", bridgev2.ErrNotLoggedIn)).
			WithSendNotice(true).WithIsCertain(true).WithErrorAsMessage()
	case refusePerhaps:
		return bridgev2.WrapErrorInStatus(errors.New("connection reset")).
			WithMessage("failed to reach Example").WithErrorReason(event.MessageStatusNetworkError).
			WithSendNotice(true).WithIsCertain(false)
	}
	if strings.HasPrefix(body, refuseOnce) {
		if _, again := a.refused.LoadOrStore(body, true); !again {
			return bridgev2.WrapErrorInStatus(errors.New("not today")).
				WithErrorAsMessage().WithSendNotice(true).WithIsCertain(true)
		}
	}
	return nil
}

// The user writes or corrects something with the app of the service, or the
// person there corrects their answer.
func (a *account) obey(portal *bridgev2.Portal, number networkid.MessageID, body string) {
	me := bridgev2.EventSender{IsFromMe: true, SenderLogin: a.ul.ID, Sender: a.self()}
	meta := func(kind bridgev2.RemoteEventType, sender bridgev2.EventSender) simplevent.EventMeta {
		return simplevent.EventMeta{Type: kind, PortalKey: portal.PortalKey, Sender: sender, Timestamp: time.Now()}
	}
	correct := func(sender bridgev2.EventSender, target networkid.MessageID, words string) {
		// Once the message is there.
		time.Sleep(2 * pause)
		a.ul.QueueRemoteEvent(&simplevent.Message[string]{
			EventMeta: meta(bridgev2.RemoteEventEdit, sender), Data: words,
			ID: target + "-corrected", TargetMessage: target,
			ConvertEditFunc: func(_ context.Context, _ *bridgev2.Portal, _ bridgev2.MatrixAPI, existing []*database.Message, words string) (*bridgev2.ConvertedEdit, error) {
				return &bridgev2.ConvertedEdit{ModifiedParts: []*bridgev2.ConvertedEditPart{{
					Part: existing[0], Type: event.EventMessage,
					Content: &event.MessageEventContent{MsgType: event.MsgText, Body: words},
				}}}, nil
			},
		})
	}
	switch body {
	case becomeRequest:
		asks := true
		a.ul.QueueRemoteEvent(&simplevent.ChatInfoChange{
			EventMeta:      meta(bridgev2.RemoteEventChatInfoChange, bridgev2.EventSender{Sender: portal.OtherUserID}),
			ChatInfoChange: &bridgev2.ChatInfoChange{ChatInfo: &bridgev2.ChatInfo{MessageRequest: &asks}},
		})
	case refuseBlock:
		a.refused.Store(refuseBlock, true)
	}
	if words, ok := strings.CutPrefix(body, correctMine); ok {
		go correct(me, number, words)
	}
	if words, ok := strings.CutPrefix(body, correctTheirs); ok {
		go correct(bridgev2.EventSender{Sender: portal.OtherUserID}, number+"-answer", words)
	}
	if words, ok := strings.CutPrefix(body, writeLater); ok {
		go func() {
			time.Sleep(10 * pause)
			a.repeat(portal, number+"-later", words)
		}()
	}
	if words, ok := strings.CutPrefix(body, writeAsMe); ok {
		a.ul.QueueRemoteEvent(&simplevent.PreConvertedMessage{
			EventMeta: meta(bridgev2.RemoteEventMessage, me), ID: number + "-phone",
			Data: &bridgev2.ConvertedMessage{Parts: []*bridgev2.ConvertedMessagePart{{
				Type: event.EventMessage, Content: &event.MessageEventContent{MsgType: event.MsgText, Body: words},
			}}},
		})
	}
}

func (a *account) repeat(portal *bridgev2.Portal, number networkid.MessageID, text string) {
	other := portal.OtherUserID
	if other == "" {
		return
	}
	go func() {
		time.Sleep(pause / 5)
		a.ul.QueueRemoteEvent(&simplevent.PreConvertedMessage{
			EventMeta: simplevent.EventMeta{
				Type: bridgev2.RemoteEventMessage, PortalKey: portal.PortalKey,
				Sender: bridgev2.EventSender{Sender: other}, Timestamp: time.Now(),
			},
			ID: number + "-answer",
			Data: &bridgev2.ConvertedMessage{Parts: []*bridgev2.ConvertedMessagePart{{
				Type:    event.EventMessage,
				Content: &event.MessageEventContent{MsgType: event.MsgText, Body: text},
			}}},
		})
	}()
}

// The framework asks for this only where the chat takes a change.
func (a *account) HandleMatrixEdit(_ context.Context, msg *bridgev2.MatrixEdit) error {
	a.repeat(msg.Portal, networkid.MessageID(fmt.Sprint(time.Now().UnixNano())), "Changed: "+msg.Content.Body)
	return nil
}

// The person there says what has arrived, so a test can count it.
func (a *account) HandleMatrixBlockUser(_ context.Context, msg *bridgev2.MatrixBlockUser) error {
	a.repeat(msg.Portal, networkid.MessageID(fmt.Sprint(time.Now().UnixNano())), fmt.Sprintf("Blocked: %t", msg.Content.Block))
	if _, refuses := a.refused.LoadAndDelete(refuseBlock); refuses {
		return errors.New("not today")
	}
	return nil
}

func (a *account) HandleMatrixAcceptMessageRequest(_ context.Context, msg *bridgev2.MatrixAcceptMessageRequest) error {
	a.repeat(msg.Portal, networkid.MessageID(fmt.Sprint(time.Now().UnixNano())), "Accepted")
	return nil
}

func (a *account) chat(kind database.RoomType, people ...networkid.UserID) *bridgev2.ChatInfo {
	members := bridgev2.ChatMemberMap{}
	members[a.self()] = bridgev2.ChatMember{EventSender: bridgev2.EventSender{IsFromMe: true, Sender: a.self()}}
	for _, person := range people {
		members[person] = bridgev2.ChatMember{EventSender: bridgev2.EventSender{Sender: person}}
	}
	list := &bridgev2.ChatMemberList{IsFull: true, MemberMap: members}
	if kind == database.RoomTypeDM {
		list.OtherUserID = people[0]
	}
	return &bridgev2.ChatInfo{Type: &kind, Members: list}
}
func (a *account) GetChatInfo(_ context.Context, portal *bridgev2.Portal) (*bridgev2.ChatInfo, error) {
	return a.chat(database.RoomTypeDM, networkid.UserID(portal.ID)), nil
}

func (a *account) ResolveIdentifier(ctx context.Context, identifier string, _ bool) (*bridgev2.ResolveIdentifierResponse, error) {
	switch identifier {
	case "nobody":
		return nil, nil
	case "broken":
		return nil, errors.New("rate limited by Example")
	case "expire":
		a.isIn.Store(false)
		a.ul.BridgeState.Send(status.BridgeState{
			StateEvent: status.StateBadCredentials, Error: "example-logged-out",
			Message: "You were logged out from another device", UserAction: status.UserActionRelogin,
		})
		return nil, nil
	}
	person := networkid.UserID(strings.TrimPrefix(identifier, "+"))
	if string(person) == string(a.ul.ID) {
		person = a.self()
	}
	ghost, err := a.ul.Bridge.GetGhostByID(ctx, person)
	if err != nil {
		return nil, err
	}
	// People choose their names themselves, so this one tries to be a link.
	name := "Person [" + identifier + "](x) *y*"
	return &bridgev2.ResolveIdentifierResponse{
		Ghost: ghost, UserID: person, UserInfo: &bridgev2.UserInfo{Name: &name, Identifiers: identifiers(person)},
		Chat: &bridgev2.CreateChatResponse{
			PortalKey:  networkid.PortalKey{ID: networkid.PortalID(person), Receiver: a.ul.ID},
			PortalInfo: a.chat(database.RoomTypeDM, person),
		},
	}, nil
}

func (a *account) GetContactList(ctx context.Context) ([]*bridgev2.ResolveIdentifierResponse, error) {
	people, err := a.SearchUsers(ctx, "")
	if err != nil {
		return nil, err
	}
	for _, person := range []string{"lid-91827364550111", "lid-91827364550112"} {
		found, err := a.ResolveIdentifier(ctx, person, false)
		if err != nil {
			return nil, err
		}
		people = append(people, found)
	}
	return people, nil
}

func (a *account) SearchUsers(ctx context.Context, query string) (out []*bridgev2.ResolveIdentifierResponse, err error) {
	if query == "nothing" {
		return nil, nil
	}
	for _, person := range []string{"15550111", "15550112"} {
		found, err := a.ResolveIdentifier(ctx, person, false)
		if err != nil {
			return nil, err
		}
		out = append(out, found)
	}
	return
}

func (a *account) CreateGroup(ctx context.Context, params *bridgev2.GroupCreateParams) (*bridgev2.CreateChatResponse, error) {
	group := networkid.PortalID("group-" + strings.ToLower(strings.ReplaceAll(params.Name.Name, " ", "-")))
	key := networkid.PortalKey{ID: group, Receiver: a.ul.ID}
	portal, err := a.ul.Bridge.GetPortalByKey(ctx, key)
	if err != nil {
		return nil, err
	}
	failed := map[networkid.UserID]*bridgev2.CreateChatFailedParticipant{}
	for _, person := range params.Participants {
		if person == "15550199" {
			failed[person] = &bridgev2.CreateChatFailedParticipant{Reason: "does not want to be added"}
		}
	}
	info := a.chat(database.RoomTypeDefault, params.Participants...)
	if params.RoomID != "" {
		err = portal.UpdateMatrixRoomID(ctx, params.RoomID, bridgev2.UpdateMatrixRoomIDParams{
			SyncDBMetadata: func() { portal.Name, portal.NameSet = params.Name.Name, true },
			ChatInfo:       info, ChatInfoSource: a.ul,
		})
		if err != nil {
			return nil, err
		}
	}
	return &bridgev2.CreateChatResponse{PortalKey: key, Portal: portal, PortalInfo: info, FailedParticipants: failed}, nil
}

func main() {
	m := mxmain.BridgeMain{
		Name: "simulated", URL: "https://example.com", Description: "Invented bridge.", Version: "0.1.0",
		Connector: &connector{},
	}
	m.InitVersion("unknown", "unknown", "unknown")
	m.Run()
}
